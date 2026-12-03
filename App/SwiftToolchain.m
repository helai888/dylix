#import "SwiftToolchain.h"
#import "ArchiveImport.h"

NSString *const TMCSwiftToolchainErrorDomain = @"Dylix.SwiftToolchain";

static NSError *SwiftError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:TMCSwiftToolchainErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}
static BOOL SwiftIsDirectory(NSString *path) {
    BOOL directory = NO;
    return path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && directory;
}
static BOOL SwiftIsFile(NSString *path) {
    BOOL directory = NO;
    return path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && !directory;
}

NSString *TMCSwiftDocumentsDirectory(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return paths.firstObject ?: NSHomeDirectory();
}

@interface TMCSwiftToolchain ()
@property(nonatomic,copy,readwrite) NSString *root;
@property(nonatomic,copy,readwrite) NSString *frameworkPath;
@property(nonatomic,copy,readwrite) NSString *runtimeDirectory;
@property(nonatomic,copy,readwrite) NSString *version;
@property(nonatomic,copy,readwrite) NSArray<NSString *> *missingComponents;
@property(nonatomic,readwrite,getter=isImported) BOOL imported;
@end

@implementation TMCSwiftToolchain

+ (NSString *)importedRootForDocuments:(NSString *)documents {
    return [[documents stringByAppendingPathComponent:@"Toolchains"] stringByAppendingPathComponent:@"Swift"];
}

+ (NSArray<NSString *> *)candidateRootsInBundle:(NSBundle *)bundle documents:(NSString *)documents {
    NSMutableArray<NSString *> *roots = [NSMutableArray new];
    NSString *bundled = [bundle.bundlePath stringByAppendingPathComponent:@"SwiftToolchain"];
    if (SwiftIsDirectory(bundled)) [roots addObject:bundled];
    NSString *imported = [self importedRootForDocuments:documents];
    NSArray<NSString *> *names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:imported error:nil]
                                  sortedArrayUsingSelector:@selector(compare:)];
    // 目录名以版本或安装时间排序，倒序让最新安装的工具链优先。
    for (NSString *name in names.reverseObjectEnumerator) {
        if ([name hasPrefix:@"."]) continue;
        NSString *root = [imported stringByAppendingPathComponent:name];
        if (SwiftIsDirectory(root)) [roots addObject:root];
    }
    return roots;
}

+ (instancetype)locateInBundle:(NSBundle *)bundle documents:(NSString *)documents {
    TMCSwiftToolchain *first = nil;
    for (NSString *root in [self candidateRootsInBundle:bundle documents:documents]) {
        TMCSwiftToolchain *toolchain = [self toolchainAtRoot:root];
        if (!toolchain) continue;
        if (toolchain.isUsable) return toolchain;
        if (!first) first = toolchain;   // 保留首处用于“缺少什么”的提示
    }
    return first;
}

+ (instancetype)toolchainAtRoot:(NSString *)root {
    if (!root.length) return nil;
    TMCSwiftToolchain *toolchain = [TMCSwiftToolchain new];
    toolchain.root = root.stringByStandardizingPath;
    NSString *imported = [self importedRootForDocuments:TMCSwiftDocumentsDirectory()];
    toolchain.imported = [toolchain.root hasPrefix:[imported stringByAppendingString:@"/"]];

    NSMutableArray<NSString *> *missing = [NSMutableArray new];
    for (NSString *relative in @[@"Frameworks/swiftc.framework/swiftc", @"swiftc.framework/swiftc", @"Frameworks/swift-frontend.framework/swift-frontend", @"swift-frontend.framework/swift-frontend"]) {
        NSString *candidate = [toolchain.root stringByAppendingPathComponent:relative];
        if (SwiftIsFile(candidate)) { toolchain.frameworkPath = candidate; break; }
    }
    if (!toolchain.frameworkPath) [missing addObject:@"Frameworks/swiftc.framework/swiftc（进程内编译器）"];

    NSString *resource = [toolchain.root stringByAppendingPathComponent:@"usr/lib/swift"];
    if (SwiftIsDirectory(resource)) {
        NSString *device = [resource stringByAppendingPathComponent:@"iphoneos"];
        toolchain.runtimeDirectory = SwiftIsDirectory(device) ? device : resource;
    }

    NSData *data = [NSData dataWithContentsOfFile:[toolchain.root stringByAppendingPathComponent:@"version.json"]];
    id info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *version = [info isKindOfClass:NSDictionary.class] ? info[@"swiftVersion"] ?: info[@"version"] : nil;
    if (![version isKindOfClass:NSString.class] || !version.length) {
        // 兼容以版本命名的导入目录，例如 swift-5.9.2。
        NSArray<NSString *> *parts = [toolchain.root.lastPathComponent componentsSeparatedByString:@"-"];
        version = parts.count > 1 ? parts.lastObject : nil;
        if (![version rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].length) version = nil;
    }
    toolchain.version = version.length ? version : @"未知";
    toolchain.missingComponents = missing;
    return toolchain;
}

- (BOOL)isUsable { return self.frameworkPath.length > 0; }

+ (NSString *)installHint {
    return @"Swift 编译器需要以已签名的 swiftc.framework 形式随 App 注入或导入：\n"
            "• 构建时放入 SwiftToolchain/Frameworks/swiftc.framework；\n"
            "• 或在“项目构建设置 → Swift 编译”导入包含该框架的工具链压缩包。\n"
            "标准库模块与 libswiftCore 存根由所选 iOS SDK 提供，不需要单独安装。";
}

// 在解压结果里定位工具链根目录：允许压缩包多包一层目录。
static NSString *SwiftToolchainRoot(NSString *directory, NSUInteger depth) {
    if (!SwiftIsDirectory(directory)) return nil;
    for (NSString *marker in @[@"Frameworks/swiftc.framework", @"swiftc.framework", @"Frameworks/swift-frontend.framework", @"swift-frontend.framework", @"usr/lib/swift"]) {
        if (SwiftIsDirectory([directory stringByAppendingPathComponent:marker])) return directory;
    }
    if (depth == 0) return nil;
    NSArray<NSString *> *names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil]
                                  sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *name in names) {
        if ([name hasPrefix:@"."] || [name isEqualToString:@"__MACOSX"]) continue;
        NSString *found = SwiftToolchainRoot([directory stringByAppendingPathComponent:name], depth - 1);
        if (found) return found;
    }
    return nil;
}

+ (instancetype)installArchiveAtURL:(NSURL *)url documents:(NSString *)documents error:(NSError **)error {
    if (!url.isFileURL || !SwiftIsFile(url.path)) {
        if (error) *error = SwiftError(TMCSwiftToolchainArchiveInvalid, @"请选择本机上的 Swift 工具链压缩包（tar / zip）。");
        return nil;
    }
    NSString *staging = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"SwiftToolchain-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSString *unpacked = [staging stringByAppendingPathComponent:@"unpacked"];
    NSFileManager *manager = NSFileManager.defaultManager;
    NSError *local = nil;
    if (![manager createDirectoryAtPath:unpacked withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&local]) {
        if (error) *error = SwiftError(TMCSwiftToolchainInstallFailed, local.localizedDescription ?: @"无法创建临时目录");
        return nil;
    }
    if (!TMCExtractArchive(url, [NSURL fileURLWithPath:unpacked isDirectory:YES], nil, nil, nil, &local)) {
        [manager removeItemAtPath:staging error:nil];
        if (error) *error = SwiftError(TMCSwiftToolchainArchiveInvalid, local.localizedDescription ?: @"压缩包无法解开");
        return nil;
    }
    NSString *root = SwiftToolchainRoot(unpacked, 2);
    if (!root) {
        [manager removeItemAtPath:staging error:nil];
        if (error) *error = SwiftError(TMCSwiftToolchainLayoutInvalid, [@"压缩包内没有 swiftc.framework 或 usr/lib/swift。\n" stringByAppendingString:[self installHint]]);
        return nil;
    }
    TMCSwiftToolchain *probe = [self toolchainAtRoot:root];
    NSString *name = [probe.version isEqual:@"未知"] ? [@"Swift-" stringByAppendingString:[NSDate.date descriptionWithLocale:nil]] : [@"Swift-" stringByAppendingString:probe.version];
    NSMutableString *safe = [NSMutableString new];
    for (NSUInteger index = 0; index < name.length; index++) {
        unichar character = [name characterAtIndex:index];
        [safe appendFormat:@"%C", (unichar)((character == '/' || character == ':' || character == ' ') ? '-' : character)];
    }
    NSString *imported = [self importedRootForDocuments:documents];
    if (![manager createDirectoryAtPath:imported withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&local]) {
        [manager removeItemAtPath:staging error:nil];
        if (error) *error = SwiftError(TMCSwiftToolchainInstallFailed, local.localizedDescription ?: @"无法创建工具链目录");
        return nil;
    }
    NSString *target = [imported stringByAppendingPathComponent:safe];
    for (NSUInteger suffix = 2; [manager fileExistsAtPath:target]; suffix++) target = [imported stringByAppendingPathComponent:[safe stringByAppendingFormat:@"-%lu", (unsigned long)suffix]];
    if (![manager moveItemAtPath:root toPath:target error:&local]) {
        [manager removeItemAtPath:staging error:nil];
        if (error) *error = SwiftError(TMCSwiftToolchainInstallFailed, local.localizedDescription ?: @"无法写入工具链目录");
        return nil;
    }
    [manager removeItemAtPath:staging error:nil];
    return [self toolchainAtRoot:target];
}

+ (BOOL)removeImportedToolchainInDocuments:(NSString *)documents error:(NSError **)error {
    NSString *imported = [self importedRootForDocuments:documents];
    if (![NSFileManager.defaultManager fileExistsAtPath:imported]) return YES;
    return [NSFileManager.defaultManager removeItemAtPath:imported error:error];
}

@end
