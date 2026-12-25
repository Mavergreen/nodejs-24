// spec: tests/embed-host-loop-test.sh -- what process.title changes in a host process (recorded, not asserted).
process.title = 'renamed';
console.log(`EVENT js-title ${process.title}`);
