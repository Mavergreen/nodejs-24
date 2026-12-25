// spec: tests/embed-host-loop-test.sh -- an uncaught error prints its stack and exits 1.
setTimeout(() => { throw new Error('host-loop uncaught'); }, 1);
