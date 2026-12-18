import { spawnSync } from 'child_process';
import { defineCommand, runMain } from 'citty';

// Starts the test databases, runs every `db-test` target, then stops the databases again.
//
// Databases that were already running (e.g. from `pnpm db-tests:up`) are left running so that a
// full run doesn't tear down a setup you're iterating against.

const COMPOSE = 'docker compose -f tests/databases/docker-compose.yml';

function run(cmd: string): number {
    const result = spawnSync(cmd, { stdio: 'inherit', shell: true });
    if (result.error) throw result.error;
    return result.status ?? 1;
}

function services(args: string): string[] {
    const result = spawnSync(`${COMPOSE} ${args}`, {
        encoding: 'utf8',
        shell: true,
        stdio: ['ignore', 'pipe', 'inherit'],
    });
    if (result.error) throw result.error;
    if (result.status !== 0) {
        throw new Error(
            `"${COMPOSE} ${args}" failed. Is Docker installed and running?`,
        );
    }
    return result.stdout.split(/\r?\n/).filter(Boolean);
}

const main = defineCommand({
    args: {
        affected: {
            type: 'boolean',
            description:
                'Only run the db tests of projects that have been affected by the changes',
            default: false,
        },
    },
    run({ args }) {
        const all = services('config --services');
        const running = new Set(services('ps --status running --services'));
        const started = all.filter((service) => !running.has(service));

        // Let Ctrl+C stop the tests (it's sent to them as well) but still stop the databases
        const ignore = () => {};
        process.on('SIGINT', ignore);
        process.on('SIGTERM', ignore);

        let status = 0;
        try {
            if (started.length > 0) {
                status = run(`${COMPOSE} up -d --wait ${started.join(' ')}`);
            }
            if (status === 0) {
                status = run(
                    args.affected
                        ? 'pnpm exec nx affected -t db-test'
                        : 'pnpm exec nx run-many -t db-test',
                );
            }
        } finally {
            if (started.length === all.length) {
                run(`${COMPOSE} down -v`);
            } else if (started.length > 0) {
                run(
                    `${COMPOSE} rm --stop --force --volumes ${started.join(' ')}`,
                );
            }
        }
        process.exit(status);
    },
});

void runMain(main);
