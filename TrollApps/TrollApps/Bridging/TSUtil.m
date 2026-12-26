//
//  TSUtil.m
//  Root spawn helper + safe runtime LaunchServices / icon queries.
//

#import "TrollApps-Bridging-Header.h"
#import <spawn.h>
#import <sys/wait.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>
#import <errno.h>

#define TA_POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1

extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *__restrict, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *__restrict, uid_t);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *__restrict, uid_t);

int TASpawnRoot(NSString *path, NSArray<NSString *> *arguments) {
    if (path.length == 0 || ![[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
        return -1;
    }

    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithArray:arguments ?: @[]];
    [args insertObject:path.lastPathComponent atIndex:0];

    NSUInteger argCount = args.count;
    char **argsC = (char **)calloc(argCount + 1, sizeof(char *));
    if (!argsC) {
        return -2;
    }

    for (NSUInteger i = 0; i < argCount; i++) {
        argsC[i] = strdup(args[i].UTF8String);
        if (!argsC[i]) {
            for (NSUInteger j = 0; j < i; j++) { free(argsC[j]); }
            free(argsC);
            return -3;
        }
    }

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_set_persona_np(&attr, 99, TA_POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);

    pid_t pid = -1;
    int spawnError = posix_spawn(&pid, path.UTF8String, &actions, &attr,
                                 (char *const *)argsC, NULL);

    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    for (NSUInteger i = 0; i < argCount; i++) { free(argsC[i]); }
    free(argsC);

    if (spawnError != 0) {
        return spawnError;
    }

    int status = 0;
    while (waitpid(pid, &status, 0) == -1) {
        if (errno != EINTR) {
            return -4;
        }
    }

    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
        return -WTERMSIG(status);
    }
    return -5;
}

NSArray<NSURL *> *TAAllInstalledBundleURLs(void) {
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) { return @[]; }

    SEL defaultSel = NSSelectorFromString(@"defaultWorkspace");
    if (![workspaceClass respondsToSelector:defaultSel]) { return @[]; }

    NSMethodSignature *defaultSig = [workspaceClass methodSignatureForSelector:defaultSel];
    if (!defaultSig) { return @[]; }
    NSInvocation *defaultInv = [NSInvocation invocationWithMethodSignature:defaultSig];
    defaultInv.selector = defaultSel;
    defaultInv.target = workspaceClass;
    [defaultInv invoke];
    id __unsafe_unretained workspace = nil;
    [defaultInv getReturnValue:&workspace];
    if (!workspace) { return @[]; }

    SEL appsSel = NSSelectorFromString(@"allInstalledApplications");
    if (![workspace respondsToSelector:appsSel]) { return @[]; }
    NSMethodSignature *appsSig = [workspace methodSignatureForSelector:appsSel];
    if (!appsSig) { return @[]; }
    NSInvocation *appsInv = [NSInvocation invocationWithMethodSignature:appsSig];
    appsInv.selector = appsSel;
    appsInv.target = workspace;
    [appsInv invoke];
    id __unsafe_unretained appsObject = nil;
    [appsInv getReturnValue:&appsObject];

    if (![appsObject isKindOfClass:[NSArray class]]) { return @[]; }

    NSMutableArray<NSURL *> *result = [NSMutableArray array];
    for (id proxy in (NSArray *)appsObject) {
        @try {
            id url = [proxy valueForKey:@"bundleURL"];
            if ([url isKindOfClass:[NSURL class]]) {
                [result addObject:(NSURL *)url];
            }
        } @catch (NSException *exception) {
            continue;
        }
    }
    return result;
}

NSString *TATrollStoreHelperPath(void) {
    BOOL (^isExecutable)(NSString *) = ^BOOL(NSString *path) {
        return path.length > 0 && [[NSFileManager defaultManager] isExecutableFileAtPath:path];
    };
    NSString * (^helperInBundle)(NSString *) = ^NSString *(NSString *bundlePath) {
        if (bundlePath.length == 0) { return nil; }
        NSString *helper = [bundlePath stringByAppendingPathComponent:@"trollstorehelper"];
        return isExecutable(helper) ? helper : nil;
    };

    // 1. SpringBoardFoundation lookup (same mechanism as upstream TrollApps).
    Class appClass = NSClassFromString(@"SBFApplication");
    if (appClass) {
        SEL sel = NSSelectorFromString(@"applicationBundleIdentifier:");
        NSMethodSignature *sig = [appClass methodSignatureForSelector:sel];
        if (sig) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            inv.selector = sel;
            inv.target = appClass;
            NSString *bundleID = @"com.opa334.TrollStore";
            [inv setArgument:&bundleID atIndex:2];
            @try {
                [inv invoke];
                id __unsafe_unretained app = nil;
                [inv getReturnValue:&app];
                if (app) {
                    id url = [app valueForKey:@"bundleURL"];
                    if ([url isKindOfClass:[NSURL class]]) {
                        NSString *found = helperInBundle([(NSURL *)url path]);
                        if (found) { return found; }
                    }
                }
            } @catch (NSException *exception) {
                // Fall through to the next lookup strategy.
            }
        }
    }

    // 2. Standard TrollStore installation location.
    NSString *standard = helperInBundle(@"/Applications/TrollStore.app");
    if (standard) { return standard; }

    // 3. LaunchServices enumeration with strict bundle identifier match.
    for (NSURL *bundleURL in TAAllInstalledBundleURLs()) {
        NSString *path = bundleURL.path;
        NSString *name = path.lastPathComponent;
        if ([name caseInsensitiveCompare:@"TrollStore.app"] == NSOrderedSame ||
            [path.lowercaseString containsString:@"com.opa334.trollstore"]) {
            NSString *found = helperInBundle(path);
            if (found) { return found; }
        }
    }

    // 4. Persistent helper installed by TrollStore 2.x (when present).
    for (NSString *candidate in @[@"/usr/bin/trollstore", @"/usr/bin/trollstorehelper", @"/usr/local/bin/trollstore"]) {
        if (isExecutable(candidate)) { return candidate; }
    }
    return nil;
}

@implementation UIImage (TAPrivateIcons)

+ (nullable UIImage *)ta_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                                          format:(int)format
                                                           scale:(CGFloat)scale {
    if (bundleIdentifier.length == 0) { return nil; }
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (![self respondsToSelector:sel]) { return nil; }
    NSMethodSignature *sig = [self methodSignatureForSelector:sel];
    if (!sig) { return nil; }
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    inv.selector = sel;
    inv.target = self;
    [inv setArgument:&bundleIdentifier atIndex:2];
    [inv setArgument:&format atIndex:3];
    [inv setArgument:&scale atIndex:4];
    [inv invoke];
    UIImage __unsafe_unretained *image = nil;
    @try {
        [inv getReturnValue:&image];
    } @catch (NSException *exception) {
        return nil;
    }
    return image;
}

@end
