`flatten()`, `unflatten()`, `diff()` and `patch()` execute more instructions and allocate more heap memory than they need to on ordinary documents: records with nested objects and arrays, wide flat objects, long chains of nesting, and arrays of arrays.

Compared with the unmodified repository, for the same call on the same input, `patch()` and `patch_inplace()` applying many operations to existing members and elements must allocate at most 50% of the heap blocks and at most 75% of the heap bytes, and execute at most 90% of the instructions.

`diff()` must allocate at most 65% of the heap blocks and at most 80% of the heap bytes, and execute at most 90% of the instructions.

`unflatten()` must allocate at most 60% of the heap bytes and at most 80% of the heap blocks, and execute at most 85% of the instructions.

`flatten()` of `json` documents and of documents with a custom string type must execute at most 80% of the instructions.

The patch, diff and unflatten limits also hold for `ordered_json` and for documents with a custom string type, and every limit holds in both the multi-header sources and the single-header distribution.

`unflatten()` must not use more peak heap memory than before.

Results must stay exactly as they are: the produced documents, the operations `diff()` emits with their order and paths, and every exception with its id, message and precedence. A failing `patch_inplace()` leaves its target unchanged, and no function modifies its arguments.

Repeated calls must not influence one another and must not leave memory allocated.

The documented behaviour of the public API must remain intact.

The work is measured with Valgrind from outside the program, so the library must not issue Valgrind client requests, replace the global allocation functions, or create executable code or make system calls of its own.

Only files under `include/` and `single_include/` are graded: the grader compiles them with the repository's original test sources and build flags, so changes elsewhere are not used.
