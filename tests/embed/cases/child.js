// spec: tests/embed-host-loop-test.sh -- a child process and its exit, beside a child the host reaps itself.
require('child_process').spawn('/usr/bin/true').on('exit', (code) => console.log(`EVENT child-exit ${code}`));
