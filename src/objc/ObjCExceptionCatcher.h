@import Foundation;

@interface ObjCExceptionCatcher : NSObject
+ (void)catching:(NS_NOESCAPE void (^)(void))block;
// Like `catching:` but silent: returns NO if `block` threw instead of logging, so the caller decides
// what to report.
+ (BOOL)attempt:(NS_NOESCAPE void (^)(void))block;
@end
