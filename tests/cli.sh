#!/bin/sh
set -eu

root=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
cli=$root/src/lbc.ros
tmp=$(mktemp -d "${TMPDIR:-/tmp}/lbc-test.XXXXXX")
trap 'rm -f "$tmp"/*; rmdir "$tmp"' 0
trap 'exit 1' HUP INT TERM

compile_and_assemble() {
    "$cli" "$@" > "$tmp/program.ll"
    llvm-as "$tmp/program.ll" -o "$tmp/program.bc"
}

expect_status() {
    expected=$1
    shift
    if "$@"; then
        actual=0
    else
        actual=$?
    fi
    if [ "$actual" -ne "$expected" ]; then
        printf 'Expected status %s, got %s: %s\n' "$expected" "$actual" "$*" >&2
        exit 1
    fi
}

compile_and_assemble "$root/tests/01_a.bf"
lli "$tmp/program.bc" > "$tmp/actual"
printf 'A' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

for fixture in 00_ruis_bf 02_helloworld 03_helloworld_loop; do
    compile_and_assemble "$root/tests/$fixture.bf"
    lli "$tmp/program.bc" > "$tmp/actual"
    case $fixture in
        02_helloworld) printf 'Hello world!' > "$tmp/expected" ;;
        *) printf 'Hello, world!' > "$tmp/expected" ;;
    esac
    cmp "$tmp/expected" "$tmp/actual"
done

compile_and_assemble "$root/tests/04_fibonacci.bf"
lli "$tmp/program.bc" > "$tmp/actual"
printf '1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

# Despite its historical filename, this fixture prints the primes below 256.
compile_and_assemble "$root/tests/05_mandelbrot.bf"
lli "$tmp/program.bc" > "$tmp/actual"
printf '%s' '2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67 71 73 79 83 89 97 101 103 107 109 113 127 131 137 139 149 151 157 163 167 173 179 181 191 193 197 199 211 223 227 229 233 239 241 251' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

printf '[+].++[>++[>+<-]<-]>>.' > "$tmp/nested.bf"
compile_and_assemble - < "$tmp/nested.bf"
lli "$tmp/program.bc" > "$tmp/actual"
printf '\000\004' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

printf '%s' '-.+.' > "$tmp/-literal name.bf"
(
    cd "$tmp"
    compile_and_assemble -- '-literal name.bf'
)
lli "$tmp/program.bc" > "$tmp/actual"
printf '\377\000' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

printf ',[.,]' > "$tmp/echo.bf"
compile_and_assemble --input "$tmp/echo.bf"
printf 'Z\377' > "$tmp/input"
lli "$tmp/program.bc" < "$tmp/input" > "$tmp/actual"
cmp "$tmp/input" "$tmp/actual"

printf '+,.' > "$tmp/comma.bf"
compile_and_assemble --input "$tmp/comma.bf"
lli "$tmp/program.bc" < /dev/null > "$tmp/actual"
printf '\000' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

compile_and_assemble "$tmp/comma.bf"
lli "$tmp/program.bc" < /dev/null > "$tmp/actual"
printf '\001' > "$tmp/expected"
cmp "$tmp/expected" "$tmp/actual"

printf '<+' > "$tmp/left.bf"
printf '+[>+]' > "$tmp/right.bf"
for side in left right; do
    compile_and_assemble "$tmp/$side.bf"
    expect_status 1 lli "$tmp/program.bc" > "$tmp/actual"
    test ! -s "$tmp/actual"
done

printf 'comment\n +]' > "$tmp/bad.bf"
expect_status 1 "$cli" "$tmp/bad.bf" > "$tmp/actual" 2> "$tmp/err"
test ! -s "$tmp/actual"
grep -F ":2:3: unmatched ']'" "$tmp/err" > /dev/null

printf '+[' > "$tmp/bad.bf"
expect_status 1 "$cli" - < "$tmp/bad.bf" > "$tmp/actual" 2> "$tmp/err"
test ! -s "$tmp/actual"
grep -F "<stdin>:1:2: unmatched '['" "$tmp/err" > /dev/null

expect_status 1 "$cli" "$tmp/missing.bf" > "$tmp/actual" 2> "$tmp/err"
test ! -s "$tmp/actual"
grep -F "missing.bf" "$tmp/err" > /dev/null

expect_status 2 "$cli" "$tmp/left.bf" "$tmp/right.bf" > "$tmp/actual" 2> "$tmp/err"
test ! -s "$tmp/actual"
grep -F "expected a single source file" "$tmp/err" > /dev/null

printf 'CLI and LLVM integration checks passed.\n'
