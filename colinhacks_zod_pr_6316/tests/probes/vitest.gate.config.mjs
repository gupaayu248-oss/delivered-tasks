// Grader-side config for the upstream regression gate (G2): every test file of packages/zod/src, always the pristine
// copies. The repository's own vitest config also turns on tsc type checking, which needs packages that are not
// vendored; this config runs the same test files for their runtime behaviour. Three files are left out because they
// import packages that are not vendored (recheck, @web-std/file, @seriousme/openapi-schema-validator); they do not
// load on the starter either.
const SRC = process.env.SRC;
const conditions = ["@zod/source", "default"];
export default {
  root: `${SRC}/packages/zod`,
  cacheDir: `${process.env.TMPDIR}/vite-cache`,
  resolve: { conditions },
  ssr: { resolve: { conditions, externalConditions: conditions } },
  test: {
    watch: false,
    isolate: true,
    silent: true,
    include: ["src/**/*.test.ts"],
    exclude: [
      "**/node_modules/**",
      "src/v4/classic/tests/datetime.test.ts",
      "src/v4/classic/tests/file.test.ts",
      "src/v4/classic/tests/to-json-schema.test.ts",
    ],
    setupFiles: [`${SRC}/scripts/fail-on-console.ts`],
  },
};
