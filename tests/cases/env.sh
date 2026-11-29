# Kernel-backed environment variables: inherited by child processes and used by planc.
mkdir test
mkdir test/env
cp arith.c test/env/arith.c
echo $OS
export FOO=bar
echo $FOO
unset FOO
c2plan test/env/arith.c -o test/env/arith.plan
planc test/env/arith.plan c2plan_sdk.plan -o test/env/arith.elf
test/env/arith.elf
