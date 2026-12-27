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

`bin/build-program.sh` and `bin/run-program.sh` each start by sending one line on the calls pipe, which names the runner's features: `@launched`, then `tests.results_per_test` and `programs.stdout`, separated by tabs.

The image has no `sbcl` command, so both scripts run `bin/test-runner`.
It loads `<slug>-test.lisp` from the folder it is given, so the scripts give it the slugs `build-program` and `run-program` and the folder `program/`.
`program/program.lisp` holds the code for both.

`./bin/run-tests-in-docker.sh` also runs `bin/run-program-tests.sh`, which builds and runs the programs in `program-tests/` with a stand-in for the caller.

[automated-test-runner]: https://github.com/exercism/v3-docs/tree/master/anatomy/track-tooling/test-runners
