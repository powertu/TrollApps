//
//  TrollApps-Bridging-Header.h
//  ObjC bridge for TrollStore root helper invocation.
//  Matches upstream TrollApps' SBFApplication / spawnRoot contract.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// Spawns a tool as root using persona override (available on iOS 14+ for platform apps).
/// Returns the helper's exit status, or a negative errno on failure.
int TASpawnRoot(NSString *path, NSArray<NSString *> *arguments);

/// Runtime lookup of installed application bundle URLs via LSApplicationWorkspace.
NSArray<NSURL *> * _Nonnull TAAllInstalledBundleURLs(void);

/// Resolves /.../TrollStore.app/trollstorehelper, or nil when TrollStore is absent.
NSString * _Nullable TATrollStoreHelperPath(void);

/// Private SpringBoardFoundation class is resolved dynamically at install time
/// (NSClassFromString + dlopen). Do NOT declare it here: a compile-time
/// Objective-C class reference makes dyld load SpringBoardFoundation.framework
/// at app launch, which destabilises UIKit / SwiftUI text input on iOS 16.

@interface UIImage (TAPrivateIcons)
+ (nullable UIImage *)ta_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                          format:(int)format
                                                           scale:(CGFloat)scale;
@end
