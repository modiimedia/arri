import { defineConfig, generators, servers } from 'arri';
import { readFileSync } from 'fs';
import path from 'pathe';

const prettierConfig = JSON.parse(
    readFileSync(path.resolve(__dirname, '../../../.prettierrc'), {
        encoding: 'utf-8',
    }),
);

export default defineConfig({
    server: servers.tsServer({
        serverEntry: 'server.ts',
        port: 2020,
    }),
    generators: [
        generators.typescriptClient({
            clientName: 'TestClient',
            outputFile: path.resolve(
                __dirname,
                '../../clients/ts/testClient.g.ts',
            ),
            prettierOptions: prettierConfig,
            features: {
                validateFn: true,
                cloneFn: true,
                validatorObj: true,
            },
        }),
        generators.typescriptClient({
            clientName: 'TestClientPrefixed',
            outputFile: path.resolve(
                __dirname,
                '../../clients/ts/tsClientPrefixed.g.ts',
            ),
            typePrefix: 'Foo',
            prettierOptions: prettierConfig,
            rootService: 'tests',
            features: {
                validateFn: false,
                cloneFn: false,
                validatorObj: false,
            },
        }),
        // The Dart, Kotlin, Rust and Swift generators still read the v1 app definition format. They're
        // re-enabled as each one is ported to v2.
    ],
});
