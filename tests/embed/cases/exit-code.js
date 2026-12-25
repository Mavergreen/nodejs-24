// spec: tests/embed-host-loop-test.sh -- process.exit reaches the host's exit handler, which stops Node.
setTimeout(() => console.log('EVENT unreachable'), 50);
process.exit(7);
