Ordinary Vitest runs show excessive compiled-source characters as source maps grow; across the `threads`, `forks`, `vmThreads`, and `vmForks` pools, ordinary runs should compile modules with zero inline source-map payload, and map-heavy modules should use at most 75% of the unfixed compiled-source characters at the same input size. (S1)

Test values, error kinds and messages, and mapped stack locations must remain the same, including when a failed load is retried. (S2)

Filesystem-cached runs must preserve mappings after both the first load and a reload, while a debugger attached to the main process must still receive a usable source map; closing the debugger must restore the ordinary-run behavior. (S3)

After a file changes, subsequent runs must use the current code and mapping. (S4)

Existing public test behavior and the project's diagnostic policies must remain intact. (S5)

Only files under `packages/vitest/src/`, `packages/utils/src/` and `packages/web-worker/src/` are graded: the grader builds them with the repository's original package manifests, lockfile, build configuration and tests, so changes elsewhere are not used.
