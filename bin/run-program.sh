#!/usr/bin/env sh

# Synopsis:
# Run the program that bin/build-program.sh built, once.

# Arguments:
# $1: path to the folder that holds the built program

# The caller sets INTEROP_CALLS and INTEROP_REPLIES to the paths of two named
# pipes, and the program's library uses them.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$1" || exit 1

# The build leaves main-traced.fasl when the traced copy of main.lisp compiled.
features='tests.results_per_test\tprograms.stdout\tprograms.structured_errors'
if [ -f main-traced.fasl ]; then
    features="${features}\tprograms.executed_lines\tprograms.stdout_per_line"
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf "@launched\t${features}\n" >&9
fi

if [ ! -f main.fasl ]; then
    echo "main.fasl is missing. Build the program with bin/build-program.sh first." >&2
    exit 1
fi

# The image has no sbcl command. bin/test-runner loads <slug>-test.lisp from
# its second argument, so this makes it load program/run-program-test.lisp.
# It also creates results.json in its third argument before it loads anything,
# and that file is never written, so it goes in /tmp.
exec "${runner_dir}/bin/test-runner" run-program "${runner_dir}/program/" /tmp/
