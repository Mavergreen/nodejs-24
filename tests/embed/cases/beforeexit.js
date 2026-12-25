// spec: tests/embed-host-loop-test.sh -- beforeExit may schedule work once; exit is emitted exactly once.
let scheduled = false;
process.on('beforeExit', () => {
  console.log('EVENT beforeExit');
  if (!scheduled) { scheduled = true; setTimeout(() => console.log('EVENT late-timer'), 5); }
});
process.on('exit', () => console.log('EVENT exit'));
