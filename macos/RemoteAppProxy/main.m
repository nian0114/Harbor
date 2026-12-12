#import <AppKit/AppKit.h>

// Each generated launcher has its own bundle ID and activation history.
@interface RemoteAppProxy : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSRunningApplication *harbor;
@property(nonatomic) BOOL opening;
@end

@implementation RemoteAppProxy
- (void)stop:(NSNotification *)notification {
    [NSApp terminate:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSBundle *bundle = NSBundle.mainBundle;
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(stop:)
        name:@"HarborRemoteAppClosed" object:bundle.bundleIdentifier suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(hostExited:)
        name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [self dispatchShortcut];
}
- (void)hostExited:(NSNotification *)notification {
    if ([self.harbor isEqual:notification.userInfo[NSWorkspaceApplicationKey]]) [NSApp terminate:nil];
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.harbor) [self dispatchShortcut];
}
- (void)dispatchShortcut {
    if (self.opening) return;
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSURL *app = [NSURL fileURLWithPath:info[@"HarborApplication"]];
    NSURL *file = [NSURL fileURLWithPath:info[@"HarborShortcut"]];
    self.opening = YES;
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    [NSWorkspace.sharedWorkspace openURLs:@[file] withApplicationAtURL:app configuration:config
        completionHandler:^(NSRunningApplication *running, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.opening = NO;
                if (!running || running.terminated || error) {
                    if (error) [NSApp presentError:error];
                    [NSApp terminate:nil];
                    return;
                }
                self.harbor = running;
            });
        }];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) RemoteAppProxy *delegate = [RemoteAppProxy new];
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app run];
        app.delegate = nil;
    }
    return 0;
}
