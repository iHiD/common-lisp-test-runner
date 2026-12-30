# Common Lisp Test Runner

(_c.f._ For full details and up to date documentation on automated test running for Exercism see [the docs here][automated-test-runner].)

## Interface

The script that the docker image runs takes three arguments:

1. the test slug
2. the input directory namestring 
3. the output directory namestring

## Local Test Running

There is a shell script `./bin/run-local.sh` which will allow one to run the docker image on tests on one's local machine. It creates appropriate mount points so the test-runner can access all needed files.

Note: this script mush be run from the root directory of the repository.

For example:

```
./bin/run-local.sh basics ../v3/languages/common-lisp/exercises/concept/basics .
```

Will run the tests from the provided directory and put the `results.json` file in the current directory.


## Running a program

A caller that runs one program several times builds it once, so building and running are two scripts.

`./bin/build-program.sh <program-dir>` compiles each `.lisp` file in that folder with `compile-file`, and leaves a `.fasl` file next to it.
It compiles and loads the other files in name order, and then compiles `main.lisp`, so `main.lisp` can use their packages.
The compiler's errors and warnings go to the error output, one to a line, as the file, the line and the message (`main.lisp:8: undefined variable: MAIN::STEPS`).
An error or a full warning from the compiler gives exit code 1.
A style warning, such as a call to a function that is never defined, leaves the exit code at 0.

`./bin/run-program.sh <program-dir>` loads the `.fasl` files from that folder once, in the same order.
The caller sets `INTEROP_CALLS` and `INTEROP_REPLIES` to the paths of two named pipes before it starts the script.
The program inherits them, and its library uses them to send each call to the caller and read the reply.
The program's output and exit code are its own.
If the program stops with an error, the script prints the error's type and message to the error output and exits with 1.

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test`, `programs.stdout`, `programs.executed_lines`, `programs.structured_errors` and `programs.stdout_per_line`, separated by tabs.

### Errors as events

The build sends each error and full warning on the calls pipe as `@error_raised`, as well as writing it to the error output.
A reader error, such as a missing bracket, has the kind `syntax`, and anything else has the kind `compile`.
Each has its line, the condition's type, the message, `file`, `start_column` (counted from 1) when the line is known, and `raw`, the line written to the error output.
A style warning lets the build pass, so it isn't sent.

If the program stops with an error, the run sends `@error_raised` with the kind `runtime`, the condition's type and the message.
A traced run also sends the line the error happened on, and one `@error_frame_added` for each function call it happened in, innermost first, with the top level last and no function name.

### Tracing the lines that run

The build compiles `main.lisp` a second time with the tracer in `program/trace.lisp`, to `main-traced.fasl`, and the run loads that file in place of `main.fasl`.
The tracer's reader notes the line of each list, and wraps each top-level form in a macro that runs SBCL's code walker (`sb-walker`) over the expanded form.
The walker puts a call in front of each form read from the file, and after each assignment and binding of a variable named in the file.
The run then sends these events on the calls pipe:

- `@line_started` before each line, and again each time the first form on a line runs, so each pass of a loop shows.
- `@variable_changed` for each variable that a line sets, binds or changes through a place (`(setf (gethash :k table) 1)` reports `table`), with the value as `prin1` writes it in lower case.
  A function's parameters are sent with its `defun` line.
- `@lines_stopped` after 10,000 lines, after which the program carries on untraced.

If the world's interop library has `interop:connect`, the run calls it before loading `main-traced.fasl`, so the events come after `program_started`, and writes each event with `interop:send`, so each call flushes them.
Otherwise the tracer opens the calls pipe itself and flushes each event.
If the traced copy fails to compile, the build deletes it, and the run sends `@launched` without `programs.executed_lines`.

Some changes send no event: a change made inside a function that the program calls, such as `(nreverse items)`, and a change to a structure through a variable that isn't named in the place.
A loop written on one line shows as one step per pass.

### Output with its line

A traced run replaces `*standard-output*` with a stream that keeps what the program prints until the line changes, a variable changes, the program calls the world or the program ends.
Then it sends the text as `@stdout_written` with the line that printed it.
A function binds the line again, so `(format t "~A" (greet))` sends what `greet` prints with `greet`'s lines, and the rest with the caller's line.
The text also goes to the real standard output, as before.
The interop library flushes standard output before each call, so prints and calls stay in order.
An untraced run sends no `@stdout_written`, and `@launched` leaves out `programs.stdout_per_line`.

The image has no `sbcl` command, so both scripts run `bin/test-runner`.
It loads `<slug>-test.lisp` from the folder it is given, so the scripts give it the slugs `build-program` and `run-program` and the folder `program/`.
`program/program.lisp` holds the code for both.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

[automated-test-runner]: https://github.com/exercism/v3-docs/tree/master/anatomy/track-tooling/test-runners
