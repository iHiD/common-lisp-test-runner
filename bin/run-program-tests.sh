#!/usr/bin/env sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    INTEROP_CALLS="${work_dir}/build-calls" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each call as name:line, and answers each one.
# The program can move twice, and the test chooses the reply to turn_left.
# $1: reply to turn_left
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2> "${work_dir}/error-output" &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        # Opening the replies pipe for reading too means this open doesn't wait
        # for a program that never opens it.
        exec 3< "${work_dir}/calls" 4<> "${work_dir}/replies"
        moves=0
        while IFS="$(printf '\t')" read -r name line <&3; do
            echo "${name}:${line}" >> "${work_dir}/received"
            case "${name}" in @*) continue ;; esac
            case "${name}" in
                can_move)
                    if [ "${moves}" -lt 2 ]; then printf 'ok\ttrue\n' >&4; else printf 'ok\tfalse\n' >&4; fi
                    ;;
                move)
                    moves=$((moves + 1))
                    printf 'ok\n' >&4
                    ;;
                turn_left) printf '%b\n' "$1" >&4 ;;
                *) printf 'ok\n' >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller stops once the program's end of the calls pipe closes, after
    # it has read the events the program sent before it stopped.
    wait "${caller}" 2> /dev/null
    # The output test checks the output events, so the other tests leave them out.
    received=$(grep -v '^@stdout_written:' "${work_dir}/received" | tr '\n' ' ')
    output=$(tr '\n' ' ' < "${work_dir}/output")
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

launched="$(printf '@launched:tests.results_per_test\tprograms.stdout\tprograms.structured_errors\tprograms.executed_lines\tprograms.stdout_per_line')"
# Line 13 calls finish, so lines 7 and 8 run after it. A reply of done or error to turn_left stops the program before line 8.
expected_calls="${launched} program_started:0 @line_started:6 @line_started:10 @line_started:11 can_move:11 @line_started:12 move:12 @line_started:11 can_move:11 @line_started:12 move:12 @line_started:11 can_move:11 @line_started:13 @line_started:7 turn_left:7 "

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they needed the code, because only the built files are left.
rm "${work_dir}"/program/*.lisp

run_program 'ok'
check "maze, ok: calls" "${received}" "${expected_calls}@line_started:8 "
check "maze, ok: output" "${output}" "Starting Finished "
check "maze, ok: exit code" "${program_exit_code}" 0

run_program 'done'
check "maze, done: calls" "${received}" "${expected_calls}"
check "maze, done: output" "${output}" "Starting "
check "maze, done: exit code" "${program_exit_code}" 0

run_program 'error\tYou walked into a wall'
check "maze, error: calls" "${received}" "${expected_calls}"
check "maze, error: output" "${output}" "Starting "
check "maze, error: exit code" "${program_exit_code}" 1

echo "variables: each change comes with the line that made it"
build_program program-tests/variables
check "variables: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "variables: calls" "${received}" "$(printf '%s ' \
    "${launched}" "program_started:0" \
    "@line_started:6" "@line_started:10" \
    "@line_started:17" "@variable_changed:17	*steps*	0" \
    "@line_started:18" "@variable_changed:10	n	2" \
    "@line_started:11" "@variable_changed:11	walked	0" \
    "@line_started:12" "@variable_changed:12	i	0" \
    "@line_started:13" "move:13" "@line_started:14" "@variable_changed:14	walked	1" "@variable_changed:14	i	1" \
    "@line_started:13" "move:13" "@line_started:14" "@variable_changed:14	walked	2" "@variable_changed:14	i	2" \
    "@line_started:15" "@variable_changed:18	*steps*	2" \
    "@line_started:19" "@variable_changed:19	names	(\"a\" \"b\")" \
    "@line_started:20" "@variable_changed:20	name	\"a\"" \
    "@line_started:21" "@variable_changed:6	text	\"a\"" "@line_started:7" "@line_started:8" \
    "@variable_changed:21	name	\"b\"" \
    "@line_started:21" "@variable_changed:6	text	\"b\"" "@line_started:7" "@line_started:8" \
    "@line_started:22" "turn_left:22")"
check "variables: output" "${output}" "a b "

echo "line-limit: the program stops sending lines after 10,000"
build_program program-tests/line-limit
run_program 'ok'
check "line-limit: lines" "$(grep -c '^@line_started:' "${work_dir}/received")" 10000
check "line-limit: stopped" "$(grep -c '^@lines_stopped:' "${work_dir}/received")" 1
check "line-limit: last call" "$(tail -n 1 "${work_dir}/received")" "turn_left:9"
check "line-limit: output" "${output}" "12000 "

echo "output: each print comes with the line that printed it"
build_program program-tests/output
run_program 'ok'
check "output: events" "$(grep -e '^@stdout' -e '^move' "${work_dir}/received" | tr '\n' ' ')" "$(printf '%s ' \
    '@stdout_written:7	Hello, Bob\n' \
    '@stdout_written:10	Got 3\n' \
    '@stdout_written:11	Moving' \
    'move:11' \
    '@stdout_written:12	 and done')"
check "output: output" "${output}" "Hello, Bob Got 3 Moving and done"

echo "does-not-compile: the build fails and names the line"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
if ! grep -q '^main.lisp:8: ' "${work_dir}/build-output"; then
    echo "does-not-compile: the build's output doesn't name line 8"
    cat "${work_dir}/build-output"
    exit_code=1
fi

expected_error="$(printf '@error_raised\tcompile\t8\tSIMPLE-PROGRAM-ERROR\t(COUNT) is not a symbol and cannot be used as a local variable.\tfile\tmain.lisp\tstart_column\t8\traw\tmain.lisp:8: (COUNT) is not a symbol and cannot be used as a local variable.')"
check "does-not-compile: error event" "$(tail -n 1 "${work_dir}/build-calls")" "${expected_error}"

echo "does-not-compile: a run of a program that was never built"
run_program 'ok'
check "does-not-compile: run exit code" "${program_exit_code}" 1
check "does-not-compile: calls" "${received}" "$(printf '@launched:tests.results_per_test\tprograms.stdout\tprograms.structured_errors') "

echo "syntax-error: the build sends the line and column of a missing bracket"
build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: error event" "$(tail -n 1 "${work_dir}/build-calls" | cut -f 1-9)" "$(printf '@error_raised\tsyntax\t6\tEND-OF-FILE\tend of file\tfile\tmain.lisp\tstart_column\t1')"

echo "runtime-error: the run sends the error's line and the calls it happened in"
build_program program-tests/runtime-error
run_program 'ok'
check "runtime-error: exit code" "${program_exit_code}" 1
check "runtime-error: events" "$(grep -e '^@error' -e '^move' "${work_dir}/received" | tr '\n' ' ')" "$(printf '%s ' \
    "move:12" \
    "@error_raised:runtime	7	TYPE-ERROR	The value 5 is not of type LIST" \
    "@error_frame_added:7	main.lisp	inner" \
    "@error_frame_added:10	main.lisp	outer" \
    "@error_frame_added:13	main.lisp")"

if [ ${exit_code} -eq 0 ]; then
    echo "run-program tests passed"
fi

exit ${exit_code}
