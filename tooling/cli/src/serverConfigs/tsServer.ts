import { existsSync } from 'node:fs';
import * as fs from 'node:fs/promises';

import { Generator, isAppDefinition } from '@arrirpc/codegen-utils';
import {
    AppDefinition,
    camelCase,
    kebabCase,
    removeDisallowedChars,
} from '@arrirpc/codegen-utils';
import { FSWatcher } from 'chokidar';
import type { Hooks } from 'crossws';
import { serve } from 'crossws/server';
import esbuild from 'esbuild';
import { replace } from 'esbuild-plugin-replace';
import { type globby } from 'globby';
import path from 'pathe';
import prettier from 'prettier';
import type { Server, ServerOptions } from 'srvx';

import { isInsideDir, logger } from '../common';
import { createWindowsCompatibleImportPath, isOnWindows } from './_common';
import { defineServerConfig } from './_config';

export function tsServer(serverConfig?: TsServerConfig) {
    return defineServerConfig({
        devArgs: undefined,
        async devFn(_, generators) {
            const resolvedConfig: Required<TsServerConfig> = {
                port: serverConfig?.port ?? defaultTsServerConfig.port,
                entry: serverConfig?.entry ?? defaultTsServerConfig.entry,
                serverEntry:
                    serverConfig?.serverEntry ??
                    defaultTsServerConfig.serverEntry,
                rootDir: serverConfig?.rootDir ?? defaultTsServerConfig.rootDir,
                srcDir: serverConfig?.srcDir ?? defaultTsServerConfig.srcDir,
                procedureDir:
                    serverConfig?.procedureDir ??
                    defaultTsServerConfig.procedureDir,
                procedureGlobPatterns:
                    serverConfig?.procedureGlobPatterns ??
                    defaultTsServerConfig.procedureGlobPatterns,
                buildDir:
                    serverConfig?.buildDir ?? defaultTsServerConfig.buildDir,
                esbuild: serverConfig?.esbuild ?? defaultTsServerConfig.esbuild,
                https: serverConfig?.https ?? defaultTsServerConfig.https,
                http2: serverConfig?.http2 ?? defaultTsServerConfig.http2,
                devServer:
                    serverConfig?.devServer ?? defaultTsServerConfig.devServer,
            };
            await startDevServer(resolvedConfig, generators);
        },
        buildArgs: undefined,
        async buildFn(args, generators) {
            const resolvedConfig: Required<TsServerConfig> = {
                port: serverConfig?.port ?? 3000,
                entry: serverConfig?.entry ?? 'app.ts',
                serverEntry:
                    serverConfig?.serverEntry ??
                    defaultTsServerConfig.serverEntry,
                rootDir: serverConfig?.rootDir ?? defaultTsServerConfig.rootDir,
                srcDir: serverConfig?.srcDir ?? defaultTsServerConfig.srcDir,
                procedureDir:
                    serverConfig?.procedureDir ??
                    defaultTsServerConfig.procedureDir,
                procedureGlobPatterns:
                    serverConfig?.procedureGlobPatterns ??
                    defaultTsServerConfig.procedureGlobPatterns,
                buildDir:
                    serverConfig?.buildDir ?? defaultTsServerConfig.buildDir,
                esbuild: serverConfig?.esbuild ?? defaultTsServerConfig.esbuild,
                https: serverConfig?.https ?? defaultTsServerConfig.https,
                http2: serverConfig?.http2 ?? defaultTsServerConfig.http2,
                devServer:
                    serverConfig?.devServer ?? defaultTsServerConfig.devServer,
            };
            const appEntry = path.resolve(
                resolvedConfig.rootDir,
                resolvedConfig.srcDir,
                resolvedConfig.entry,
            );
            if (!existsSync(appEntry)) {
                throw new Error(`Unable to find entry at ${appEntry}`);
            }
            await startBuild(generators, resolvedConfig, args.skipCodegen);
        },
    });
}

export interface TsServerConfig {
    port?: number;
    entry?: string;
    serverEntry?: string;
    rootDir?: string;
    srcDir?: string;
    procedureDir?: string | false;
    /**
     * this defaults to ["***\/*\*.rpc.ts"]
     */
    procedureGlobPatterns?: string[];
    buildDir?: string;
    esbuild?: Omit<
        esbuild.BuildOptions,
        | 'bundle'
        | 'format'
        | 'outfile'
        | 'outdir'
        | 'entryNames'
        | 'entryPoints'
        | 'packages'
    >;
    /**
     * Serve HTTPS. `cert` and `key` are file paths or PEM strings.
     */
    https?:
        | {
              cert: string;
              key: string;
              passphrase?: string;
          }
        | false;
    /**
     * Serve HTTP/2 (Node only)
     */
    http2?: boolean;
    devServer?: {
        /**
         * Use this to add directories outside of the srcDir that should trigger a dev server reload
         */
        additionalWatchDirs?: string[];
        /**
         * If you want to serve both https and http on the dev server
         */
        httpWithHttps?: boolean;
        httpWithHttpsPort?: number;
    };
}

const defaultTsServerConfig: Required<TsServerConfig> = {
    port: 3000,
    entry: 'app.ts',
    serverEntry: '',
    rootDir: '.',
    srcDir: 'src',
    procedureDir: 'procedures',
    procedureGlobPatterns: ['**/*.rpc.ts'],
    buildDir: '.arri',
    esbuild: {},
    https: false,
    http2: false,
    devServer: {
        additionalWatchDirs: undefined,
        httpWithHttps: undefined,
        httpWithHttpsPort: undefined,
    },
};

/////// PRODUCTION BUILD //////////

export async function startBuild(
    generators: Generator<any>[],
    serverConfig: Required<TsServerConfig>,
    skipCodeGen = false,
) {
    logger.log('Bundling server....');
    const appEntry = path.resolve(
        serverConfig.rootDir,
        serverConfig.srcDir,
        serverConfig.entry,
    );
    if (
        !existsSync(
            path.resolve(
                serverConfig.rootDir,
                serverConfig.srcDir,
                serverConfig.entry,
            ),
        )
    ) {
        logger.error(`Unable to find entry at ${appEntry}`);
        process.exit(1);
    }
    await setupWorkingDir(serverConfig);
    await Promise.all([
        createAppWithRoutesModule(serverConfig),
        createServerEntryFile(serverConfig),
        // createCodegenEntryFile(serverConfig),
    ]);

    await bundleAppEntry(serverConfig);
    logger.log('Finished bundling');
    const clientCount = generators.length ?? 0;
    if (!skipCodeGen) {
        logger.log('Generating Arri app definition (__definition.json)');
        let appImportPath = path.resolve(
            serverConfig.rootDir,
            '.output',
            OUT_APP_FILE,
        );
        // dumb windows things
        if (isOnWindows()) {
            appImportPath = createWindowsCompatibleImportPath(appImportPath);
        }
        const app = ((await import(appImportPath)) as AppModule).default;
        const appDef = app.getAppDefinition();
        if (isAppDefinition(appDef) && clientCount > 0) {
            await fs.writeFile(
                path.resolve(
                    serverConfig.rootDir,
                    '.output',
                    '__definition.json',
                ),
                JSON.stringify(appDef),
            );
            const startTime = new Date().getTime();
            logger.log(`Generating ${clientCount} client(s)...`);
            await Promise.all(
                generators.map((generator) => generator.run(appDef, false)) ??
                    [],
            );
            logger.log(
                `${clientCount} client(s) generated in ${new Date().getTime() - startTime}ms`,
            );
        } else {
            logger.warn(
                'No client generators specified. Skipping client codegen.',
            );
        }
    } else {
        logger.log('Skipping codegen');
    }
    logger.success(
        `Build finished! You can start your server by running "node .output/${OUT_SERVER_ENTRY}"`,
    );
    process.exit(0);
}

async function bundleAppEntry(
    config: Required<TsServerConfig>,
    _allowCodegen = true,
) {
    const appEntry = path.resolve(
        config.rootDir,
        config.buildDir,
        GEN_APP_FILE,
    );
    await esbuild.build({
        ...config.esbuild,
        entryPoints: [appEntry],
        platform: config.esbuild.platform ?? 'node',
        target: config.esbuild.target ?? 'node22',
        bundle: true,
        packages: 'external',
        format: 'esm',
        sourcemap: config.esbuild.sourcemap ?? true,
        minify: config.esbuild.minify ?? true,
        banner: {
            js: `import { createRequire as topLevelCreateRequire } from 'module';
const require = topLevelCreateRequire(import.meta.url);`,
        },
        allowOverwrite: true,
        outfile: path.resolve(config.rootDir, '.output', OUT_APP_FILE),
    });
}

export async function createServerEntryFile(config: Required<TsServerConfig>) {
    if (config.serverEntry) {
        const buildEntry = path.resolve(
            config.rootDir,
            config.srcDir,
            config.serverEntry,
        );
        await esbuild.build({
            ...config.esbuild,
            entryPoints: [buildEntry],
            platform: config.esbuild.platform ?? 'node',
            target: config.esbuild.target ?? 'node20',
            bundle: false,
            packages: 'external',
            format: 'esm',
            sourcemap: true,
            minifyWhitespace: true,
            banner: {
                js: `import { createRequire as topLevelCreateRequire } from 'module';
const require = topLevelCreateRequire(import.meta.url);`,
            },
            plugins: [replace({ 'virtual:arri/app': './app.mjs' })],
            allowOverwrite: true,
            outfile: path.resolve(config.rootDir, '.output', OUT_SERVER_ENTRY),
        });
        return;
    }
    const appModule = path.resolve(config.rootDir, config.srcDir, config.entry);
    const appImportParts = path
        .relative(path.resolve(config.rootDir, config.srcDir), appModule)
        .split('.');
    appImportParts.pop();
    const virtualEntry = createServerEntryTemplate(config);
    await fs.writeFile(
        path.resolve(config.rootDir, '.output', OUT_SERVER_ENTRY),
        virtualEntry,
    );
}

export function createServerEntryTemplate(
    config: Required<TsServerConfig>,
): string {
    const tls =
        typeof config.https === 'object'
            ? `tls: ${JSON.stringify({
                  cert: config.https.cert,
                  key: config.https.key,
                  passphrase: config.https.passphrase,
              })},`
            : '';
    return `import { serve } from '@arrirpc/server/serve';
import app from './${OUT_APP_FILE}';

async function startServer() {
    const server = serve(app, {
        port: process.env.PORT ?? ${config.port},
        hostname: process.env.HOST,
        ${tls}
        node: { http2: ${config.http2 ?? false} },
        // the app is stopped below, before the server closes
        gracefulShutdown: false,
    });
    await server.ready();
    await app.start();

    let isShuttingDown = false;
    const handleShutdown = async () => {
        if (isShuttingDown) return;
        isShuttingDown = true;
        await app.stop();
        await server.close();
        process.exit(0);
    };
    process.on('SIGTERM', handleShutdown);
    process.on('SIGINT', handleShutdown);
}

void startServer();`;
}

// async function createCodegenEntryFile(config: Required<TsServerConfig>) {
//     const appModule = path.resolve(config.rootDir, config.srcDir, config.entry);
//     const appImportParts = path
//         .relative(path.resolve(config.rootDir, config.srcDir), appModule)
//         .split('.');
//     appImportParts.pop();
//     const virtualModule = await prettier.format(
//         `
//     import { writeFileSync } from 'node:fs';
//     import path from 'node:path';
//     import app from './${OUT_APP_FILE}';

//     const __dirname = new URL(".", import.meta.url).pathname;
//     const def = app.getAppDefinition();
//     writeFileSync(
//         path.resolve(__dirname, "../.output", "__definition.json"),
//         JSON.stringify(def),
//     );
//     process.exit(0);`,
//         { tabWidth: 4, parser: 'typescript' },
//     );
//     await fs.writeFile(
//         path.resolve(config.rootDir, '.output', OUT_CODEGEN),
//         virtualModule,
//     );
// }

async function bundleFilesContext(config: Required<TsServerConfig>) {
    return await esbuild.context({
        ...config.esbuild,
        entryPoints: [
            path.resolve(config.rootDir, config.buildDir, GEN_APP_FILE),
        ],
        outfile: path.resolve(config.rootDir, '.output', OUT_APP_FILE),
        format: 'esm',
        bundle: true,
        packages: 'external',
        sourcemap: config.esbuild.sourcemap ?? true,
        target: config.esbuild.target ?? 'node20',
        platform: config.esbuild.platform ?? 'node',
    });
}

/**
 * The parts of `@arrirpc/server`'s `ArriApp` the CLI uses. The app is loaded from the user's
 * project, which has its own copy of `@arrirpc/server`, so the CLI doesn't import it.
 */
type ArriApp = {
    getAppDefinition(): AppDefinition;
    start(): Promise<void>;
    stop(options?: { graceful?: boolean }): Promise<void>;
};

/**
 * What `createServeHandlers` from `@arrirpc/server` returns
 */
type ServeHandlers = {
    fetch(request: Request): Promise<Response>;
    websocketHooks: Partial<Hooks> | undefined;
};

/**
 * The module the CLI bundles from the app entry and its procedures
 */
type AppModule = {
    default: ArriApp;
    createArriServeHandlers(): ServeHandlers;
};

///// DEV SERVER ////////

async function createDevServer(config: Required<TsServerConfig>) {
    let current: { app: ArriApp; handlers: ServeHandlers } | undefined;
    // requests and upgrades go to whichever build of the app is current, so reloads keep the port
    const serverOptions: Omit<ServerOptions, 'fetch'> = {
        silent: true,
        gracefulShutdown: false,
        node: { http2: config.http2 },
    };
    const fetch = (request: Request) =>
        current
            ? current.handlers.fetch(request)
            : Promise.resolve(
                  new Response('initializing server...', { status: 503 }),
              );
    const websocket = {
        resolve: (): Partial<Hooks> =>
            current?.handlers.websocketHooks ?? {
                upgrade: () => new Response(null, { status: 404 }),
            },
    };
    const server = serve({
        ...serverOptions,
        port: config.port,
        tls:
            typeof config.https === 'object'
                ? {
                      cert: config.https.cert,
                      key: config.https.key,
                      passphrase: config.https.passphrase,
                  }
                : undefined,
        fetch,
        websocket,
    });
    await server.ready();
    logger.info(`Listening on ${server.url}`);
    let secondaryServer: Server | undefined;
    if (config.devServer.httpWithHttps) {
        secondaryServer = serve({
            ...serverOptions,
            port: config.devServer.httpWithHttpsPort ?? config.port + 1,
            fetch,
            websocket,
        });
        await secondaryServer.ready();
        logger.info(`Serving unencrypted traffic from ${secondaryServer.url}`);
    }
    async function reload(): Promise<AppDefinition> {
        let importPath = path.resolve(
            config.rootDir,
            '.output',
            `${OUT_APP_FILE}?version=${Date.now()}`,
        );
        // dumb windows things
        if (isOnWindows()) {
            importPath = createWindowsCompatibleImportPath(importPath);
        }
        const mod = (await import(importPath)) as AppModule;
        if (current) {
            await current.app.stop({ graceful: false });
        }
        const handlers = mod.createArriServeHandlers();
        await mod.default.start();
        current = { app: mod.default, handlers };
        return mod.default.getAppDefinition();
    }
    const initialAppDef = await reload();
    return {
        server,
        secondaryServer,
        reload,
        close: async () => {
            await current?.app.stop({ graceful: false });
            await Promise.all([
                server.close(true),
                secondaryServer?.close(true),
            ]);
        },
        currentAppDef: initialAppDef,
    };
}

export async function startDevServer(
    config: Required<TsServerConfig>,
    generators: Generator<any>[],
) {
    await setupWorkingDir(config);
    const watcher = await import('chokidar');
    let fileWatcher: FSWatcher | undefined;
    await createAppWithRoutesModule(config);
    const context = await bundleFilesContext(config);
    await context.rebuild();
    const devServer = await createDevServer(config);
    let appDef = devServer.currentAppDef;
    let appDefStr = JSON.stringify(appDef);
    if (generators.length) {
        logger.info(`Running generators...`);
        await generateClientsFromDefinition(appDef, generators, true);
    } else {
        logger.warn(`No generators specified in config. Skipping codegen.`);
    }
    const cleanExit = async () => {
        await devServer.close();
        process.exit();
    };
    process.on('exit', async () => {
        await Promise.allSettled([
            fileWatcher?.close(),
            context.dispose(),
            devServer.close(),
        ]);
    });
    process.on('SIGINT', cleanExit);
    process.on('SIGTERM', cleanExit);
    async function load(_isRestart: boolean, _reason?: string) {
        if (fileWatcher) {
            await fileWatcher.close();
        }
        const srcDir = path.resolve(config.rootDir ?? '', config.srcDir);
        const dirsToWatch = [srcDir];
        if (config.esbuild.alias) {
            for (const key of Object.keys(config.esbuild.alias)) {
                const alias = config.esbuild.alias[key];
                if (alias) {
                    if (!isInsideDir(alias, srcDir)) {
                        dirsToWatch.push(alias);
                    }
                }
            }
        }
        if (config.devServer.additionalWatchDirs?.length) {
            for (const dir of config.devServer.additionalWatchDirs) {
                dirsToWatch.push(dir);
            }
        }
        const buildDir = path.resolve(config.rootDir, config.buildDir);
        const outDir = path.resolve(config.rootDir, '.output');
        fileWatcher = watcher.watch(dirsToWatch, {
            ignoreInitial: true,
            ignored: [
                buildDir,
                outDir,
                '**/.output',
                '**/dist/**',
                '**/node_modules/**',
                '**/.git/**',
            ],
        });
        fileWatcher.on('all', async (eventName, _path) => {
            if (eventName === 'addDir' || eventName === 'add') {
                return;
            }
            await createAppWithRoutesModule(config);
            try {
                const reloadStart = new Date().getTime();
                logger.log(
                    'Change detected. Bundling files and restarting server....',
                );
                await context.rebuild();
                const newAppDef = await devServer.reload();
                const newAppDefStr = JSON.stringify(newAppDef);
                logger.log(
                    `Server restarted in ${new Date().getTime() - reloadStart}ms`,
                );
                if (generators.length && newAppDefStr !== appDefStr) {
                    logger.info(
                        `App Definition updated. Regenerating clients...`,
                    );
                    await generateClientsFromDefinition(
                        newAppDef,
                        generators,
                        true,
                    );
                    appDef = newAppDef;
                    appDefStr = newAppDefStr;
                }
            } catch (err) {
                logger.error('ERROR', err);
            }
        });
    }
    await load(false);
}

export interface ArriServiceConfig {
    globPatterns: string[];
}

//// CLIENT GENERATION /////

export async function generateClientsFromDefinition(
    appDef: AppDefinition,
    generators: Generator<any>[],
    isDev: boolean,
) {
    const startTime = new Date().getTime();
    try {
        const clientCount = generators.length;
        const result = await Promise.allSettled(
            generators.map((generator) => generator.run(appDef, isDev)),
        );
        logger.success(
            `Generated ${clientCount} client${clientCount === 1 ? '' : 's'} in ${new Date().getTime() - startTime}ms`,
        );
        for (const item of result) {
            if (item.status === 'rejected') {
                console.error('ERROR', item.reason);
            }
        }
    } catch (err) {
        logger.error(err);
    }
}

////// SHARED UTILS ///////

export const GEN_APP_FILE = '__arri_app.ts';
export const GEN_SERVER_ENTRY_FILE = '__arri_server.ts';
export const OUT_APP_FILE = 'app.mjs';
export const OUT_SERVER_ENTRY = 'server.mjs';
export const OUT_CODEGEN = 'codegen.mjs';

export const VIRTUAL_MODULES = {
    APP: 'virtual:arri/app',
} as const;

export async function setupWorkingDir(config: Required<TsServerConfig>) {
    const arriDir = path.resolve(config.rootDir, config.buildDir);
    const outDir = path.resolve(config.rootDir, '.output');
    if (existsSync(arriDir)) {
        await fs.rm(arriDir, { recursive: true, force: true });
    }
    if (existsSync(outDir)) {
        await fs.rm(outDir, { recursive: true, force: true });
    }
    await fs.mkdir(arriDir);
    await fs.mkdir(outDir);
}

interface RpcRoute {
    name: string;
    importName: string;
    importPath: string;
}

export async function createAppWithRoutesModule(
    config: Required<TsServerConfig>,
) {
    const glob = await import('globby');
    const appModule = path.resolve(config.rootDir, config.srcDir, config.entry);
    const appImportParts = path
        .relative(path.resolve(config.rootDir, config.buildDir), appModule)
        .split('.');
    appImportParts.pop();
    const routes: RpcRoute[] = [];
    const existingRoutes: string[] = [];
    await Promise.all(
        config.procedureGlobPatterns.map(async (pattern) => {
            const results = await getFsRouteBatch(glob.globby, pattern, config);
            for (const result of results) {
                if (!existingRoutes.includes(result.name)) {
                    routes.push(result);
                    existingRoutes.push(result.name);
                }
            }
        }),
    );
    routes.sort((a, b) => (a.name < b.name ? -1 : 1));
    const module = await prettier.format(
        `import { createServeHandlers } from '@arrirpc/server';
        import app from '${appImportParts.join('.')}';
        ${routes
            .map(
                (route) =>
                    `import ${route.importName} from '${route.importPath}';`,
            )
            .join('\n')}

        ${routes.map((route) => `app.rpc('${route.name}', ${route.importName});`).join('\n')}

        process.setSourceMapsEnabled?.(true);

        /**
         * The app's HTTP and WebSocket handlers. Adds both transports if the app has none.
         */
        export function createArriServeHandlers() {
            return createServeHandlers(app);
        }

        export default app;`,
        { parser: 'typescript', tabWidth: 4 },
    );
    await fs.writeFile(
        path.resolve(config.rootDir, config.buildDir, GEN_APP_FILE),
        module,
    );
}

export async function getFsRouteBatch(
    glob: typeof globby,
    globPattern: string,
    config: Required<TsServerConfig>,
): Promise<RpcRoute[]> {
    if (!config.procedureDir) {
        return [];
    }
    const target =
        `${config.rootDir}/${config.srcDir}/${config.procedureDir}/${globPattern}`
            .split('//')
            .join('/')
            .split('//')
            .join('/');
    const files = await glob(target, {
        onlyFiles: true,
    });
    const routes: RpcRoute[] = [];
    for (const file of files) {
        const meta = getRpcMetaFromPath(config, file);
        if (meta) {
            const importParts = path
                .relative(path.resolve(config.rootDir, config.buildDir), file)
                .split('.');
            importParts.pop();
            routes.push({
                name: meta.id,
                importName: camelCase(meta.id.split('.').join('_')),
                importPath: `./${importParts.join('.')}`,
            });
        }
    }
    return routes;
}

const disallowedNameChars = '~`!@#$%^&*()-+=[]{}\\|:;"\'<>,./';

export const getRpcMetaFromPath = (
    config: Required<TsServerConfig>,
    filePath: string,
): { id: string; httpPath: string } | undefined => {
    if (!config.procedureDir) {
        return undefined;
    }
    const resolvedFilePath = filePath.split('./').join('/');
    const parts = resolvedFilePath.split('/');
    const reversedParts = [...parts].reverse();
    const nameParts: string[] = [];

    for (const part of reversedParts) {
        if (part === config.procedureDir) {
            break;
        }
        nameParts.push(part);
    }
    const fileName = nameParts.reverse().pop() ?? '';
    const serviceParts = nameParts
        .filter((part) => part.trim().length > 0)
        .map((part) => removeDisallowedChars(part, disallowedNameChars));
    const fileNameParts = fileName.split('.');
    if (!fileNameParts.length) {
        return undefined;
    }
    const rpcName = removeDisallowedChars(
        fileNameParts[0]!,
        disallowedNameChars,
    );
    const httpParts = [
        ...serviceParts.map((part) => kebabCase(part)),
        kebabCase(rpcName),
    ];
    return {
        id: [...serviceParts, rpcName].join('.'),
        httpPath: `/${httpParts.join('/')}`,
    };
};
