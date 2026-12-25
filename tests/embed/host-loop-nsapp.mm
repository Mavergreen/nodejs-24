// platform: macOS-only -- AppKit owns the main thread, as in an Electron-shaped app on 10.9.
// spec: tests/embed-host-loop-test.sh "--nsapp" -- NSApplication -run drives the same CFRunLoop sources the
//       plain host uses (they are in the common modes); [NSApp stop:] ends it once Node has stopped.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <stdio.h>

// Nonzero, with a reason, when this process has no WindowServer session to connect to.
extern "C" int HostNSAppUnavailable(char* reason, size_t size) {
  CFDictionaryRef session = CGSessionCopyCurrentDictionary();
  if (session == NULL) {
    snprintf(reason, size, "no WindowServer session (CGSessionCopyCurrentDictionary returned NULL)");
    return 1;
  }
  CFRelease(session);
  return 0;
}

extern "C" void HostNSAppRun(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp run];
  }
}

extern "C" void HostNSAppStop(void) {
  [NSApp stop:nil];
  // -stop: takes effect after the next event; post one so -run returns now.
  NSEvent* wake = [NSEvent otherEventWithType:NSApplicationDefined location:NSZeroPoint modifierFlags:0
                                    timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
  [NSApp postEvent:wake atStart:YES];
}
