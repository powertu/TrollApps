//
//  TrollApps-Bridging-Header.h
//  Minimal ObjC bridge for TrollStore helper invocation and runtime-only
//  SpringBoard/LaunchServices queries (no private framework is linked).
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// Spawns a tool as root using persona override (available on iOS 14+ for platform apps).
/// Returns the helper's exit status, or a negative errno on failure.
int TASpawnRoot(NSString *path, NSArray<NSString *> *arguments);

/// Runtime lookup of installed application bundle URLs via LSApplicationWorkspace.
/// Returns an empty array if the private API is unavailable.
NSArray<NSURL *> * _Nonnull TAAllInstalledBundleURLs(void);

/// Resolves /.../TrollStore.app/trollstorehelper, or nil when TrollStore is absent.
NSString * _Nullable TATrollStoreHelperPath(void);

@interface UIImage (TAPrivateIcons)
+ (nullable UIImage *)ta_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                          format:(int)format
                                                           scale:(CGFloat)scale;
@end
