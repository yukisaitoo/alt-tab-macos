@import Cocoa;
#import "ExceptionGuardApplication.h"

// An Objective-C exception thrown while dispatching an event is reported and swallowed instead of crashing the app.

@implementation ExceptionGuardApplication

- (void)sendEvent:(NSEvent *)theEvent {
    @try {
        [super sendEvent:theEvent];
    } @catch (NSException *exception) {
        [self reportException:exception];
    }
}

@end
