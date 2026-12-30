Failed validations in the v4 API are much more expensive than they need to be, and callers pay for it even when nobody ever looks at the resulting error. Building the error for a failed parse must not render the error's message text or read any data of its issues. This holds for every way an error is produced: synchronous, asynchronous, throwing and non-throwing parsing, the encode and decode variants, top-level functions and schema methods, `zod/mini`, and errors constructed directly from a list of issues.

The message must be produced only when the message or the error's string form is read, and then at most once for a given set of issues, however often it is read. Using an error's issues, name, helper methods or the error utility functions must never produce it.

After issues have been added to an existing error, producing its message must cost work that grows no faster than 1.5 times the growth in the number of issues the error holds.

A newly created error must carry no more than five own properties (enumerable or not). Every helper it offers today (`format`, `flatten`, `addIssue`, `addIssues`, `isEmpty` and the string form) must keep working, including when detached from the error and on instances of subclasses.

Initializing a foreign object, a built-in `Error` or an instance of an unrelated class as an error must not change any other object, including shared built-in prototypes and other instances of that class.

Dropped errors and their issue lists must be collectable; nothing may keep the most recently created error alive.

Everything callers can observe about errors today must stay the same: message text, string form, enumerable keys and JSON form, assigned messages, helper results, issue order, and class relationships (`instanceof`).

Only the runtime files under `packages/zod/src/` are graded: the grader runs them with the repository's original test files, configuration and scripts, so test files (anything under a `tests/` folder and any `*.test.ts` file) and changes elsewhere are not used.
