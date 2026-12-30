#!/usr/bin/env sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.lisp as its entry file

# Output:
# The compiler's errors and warnings on the error output, each with its file and line.
# The compiled files are left in the folder as .fasl files.
# The exit code is 0 if the program built, and 1 otherwise.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

# The build inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the build's errors.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' >&9
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$1" || exit 1

# The image has no sbcl command. bin/test-runner loads <slug>-test.lisp from
# its second argument, so this makes it load program/build-program-test.lisp.
# It also creates results.json in its third argument before it loads anything,
# and that file is never written, so it goes in /tmp.
exec "${runner_dir}/bin/test-runner" build-program "${runner_dir}/program/" /tmp/
