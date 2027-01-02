import { defineBuildConfig } from 'unbuild';

export default defineBuildConfig({
    entries: [{ input: './src/_index', name: 'index' }],
    rollup: {
        emitCJS: true,
        dts: {
            respectExternal: true,
        },
    },
    outDir: 'dist',
    clean: true,
    declaration: true,
    failOnWarn: true,
    externals: ['@arrirpc/core', '@arrirpc/schema', 'scule'],
});
