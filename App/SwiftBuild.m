#import "SwiftBuild.h"
#import "SwiftToolchain.h"

static BOOL SwiftDirectoryExists(NSString *path) {
    BOOL directory = NO;
    return path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && directory;
}

BOOL TMCIsSwiftSource(NSString *path) {
    return [path.pathExtension.lowercaseString isEqualToString:@"swift"];
}

NSString *TMCSwiftModuleName(NSString *product) {
    NSMutableString *name = [NSMutableString new];
    NSString *source = [product isKindOfClass:NSString.class] ? product : @"";
    for (NSUInteger index = 0; index < source.length; index++) {
        unichar character = [source characterAtIndex:index];
        BOOL safe = (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z')
                 || (character >= '0' && character <= '9') || character == '_';
        [name appendFormat:@"%C", (unichar)(safe ? character : (unichar)'_')];
    }
    if (!name.length) return @"SwiftModule";
    unichar first = [name characterAtIndex:0];
    if (first >= '0' && first <= '9') [name insertString:@"M" atIndex:0];
    return name;
}

BOOL TMCSwiftSDKIsReady(NSString *sdk) {
    NSString *swift = [sdk stringByAppendingPathComponent:@"usr/lib/swift"];
    if (!SwiftDirectoryExists(swift)) return NO;
    // 有 Swift.swiftmodule 或任意 *.swiftmodule 才算带标准库模块。
    if (SwiftDirectoryExists([swift stringByAppendingPathComponent:@"Swift.swiftmodule"])) return YES;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:swift error:nil]) {
        if ([name.pathExtension isEqualToString:@"swiftmodule"]) return YES;
    }
    return NO;
}

NSString *TMCSwiftOptimizationFlag(NSString *optimization) {
    if ([optimization isEqualToString:@"-O0"] || [optimization isEqualToString:@"-Onone"]) return @"-Onone";
    if ([optimization isEqualToString:@"-Os"] || [optimization isEqualToString:@"-Oz"]) return @"-Osize";
    if ([@[@"-O1", @"-O2", @"-O3", @"-O"] containsObject:optimization]) return @"-O";
    return @"-Onone";
}

NSString *TMCSwiftToolchainSummary(TMCSwiftToolchain *toolchain) {
    if (!toolchain) return @"未安装（未找到 swiftc.framework）";
    if (toolchain.isUsable) {
        return [NSString stringWithFormat:@"%@%@ · Swift %@", toolchain.isImported ? @"已导入" : @"随包注入", toolchain.frameworkPath.lastPathComponent, toolchain.version];
    }
    return [NSString stringWithFormat:@"不可用（缺少 %@）", [toolchain.missingComponents componentsJoinedByString:@"、"] ?: @"swiftc.framework"];
}

NSArray<NSString *> *TMCSwiftCompileArguments(TMCSwiftToolchain *toolchain, NSString *sdk, NSString *cpu,
                                              NSString *minimum, NSString *moduleName, NSString *source,
                                              NSString *object, NSDictionary *config, NSString *projectDirectory,
                                              NSString **message) {
    if (message) *message = nil;
    if (!toolchain.isUsable) {
        if (message) *message = [NSString stringWithFormat:@"工程包含 Swift 源码，但当前 Swift 编译器%@。\n%@",
                                 TMCSwiftToolchainSummary(toolchain), [TMCSwiftToolchain installHint]];
        return nil;
    }
    if (!TMCSwiftSDKIsReady(sdk)) {
        if (message) *message = @"所选 iOS SDK 不包含 Swift 标准库模块（usr/lib/swift），无法编译 Swift 源码。请改用自带 Swift 模块的 SDK，或移除 Swift 文件。";
        return nil;
    }
    NSString *module = moduleName.length ? moduleName : TMCSwiftModuleName(nil);

    // 进程内调用没有 fork/exec，必须直接用前端模式一次编译一个文件。
    NSMutableArray<NSString *> *arguments = [@[@"swiftc", @"-frontend", @"-c", @"-primary-file", source,
                                               @"-o", object,
                                               @"-target", [NSString stringWithFormat:@"%@-apple-ios%@", cpu, minimum],
                                               @"-sdk", sdk,
                                               @"-module-name", module,
                                               @"-swift-version", [config[@"swiftVersion"] isEqual:@"6"] ? @"6" : @"5",
                                               TMCSwiftOptimizationFlag(config[@"optimization"]),
                                               @"-g"] mutableCopy];

    // 标准库模块在 SDK 的 usr/lib/swift（扁平布局）里，作为搜索路径交给前端。
    NSString *sdkSwift = [sdk stringByAppendingPathComponent:@"usr/lib/swift"];
    if (SwiftDirectoryExists(sdkSwift)) [arguments addObjectsFromArray:@[@"-I", sdkSwift]];
    // 工具链自带标准库时以它为准：resource-dir 指向包含 iphoneos 的那一层，保留 shims。
    if (toolchain.runtimeDirectory) {
        NSString *resource = [toolchain.runtimeDirectory.lastPathComponent isEqualToString:@"iphoneos"]
            ? toolchain.runtimeDirectory.stringByDeletingLastPathComponent : toolchain.runtimeDirectory;
        [arguments addObjectsFromArray:@[@"-resource-dir", resource]];
        [arguments addObjectsFromArray:@[@"-I", toolchain.runtimeDirectory]];
    }
    [arguments addObjectsFromArray:@[@"-module-cache-path",
                                     [object.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"SwiftModuleCache"]]];
    if (projectDirectory.length) [arguments addObjectsFromArray:@[@"-I", projectDirectory]];

    // Swift 侧只能通过 Clang 导入器看 C / Objective-C 头文件。
    [arguments addObjectsFromArray:@[@"-Xcc", @"-isysroot", @"-Xcc", sdk]];
    [arguments addObjectsFromArray:@[@"-Xcc", [@"-F" stringByAppendingString:[sdk stringByAppendingPathComponent:@"System/Library/Frameworks"]]]];
    for (NSString *relative in config[@"includeDirectories"]) {
        if (![relative isKindOfClass:NSString.class]) continue;
        NSString *path = [relative isEqualToString:@"."] ? projectDirectory : [projectDirectory stringByAppendingPathComponent:relative];
        if (path) [arguments addObjectsFromArray:@[@"-Xcc", [@"-I" stringByAppendingString:path]]];
    }
    for (NSString *define in config[@"defines"]) {
        if (![define isKindOfClass:NSString.class] || !define.length) continue;
        [arguments addObjectsFromArray:@[@"-D", define]];
        [arguments addObjectsFromArray:@[@"-Xcc", [@"-D" stringByAppendingString:define]]];
    }
    for (NSString *flag in config[@"swiftFlags"]) {
        if (![flag isKindOfClass:NSString.class] || ![flag hasPrefix:@"-"]) continue;
        if ([flag isEqualToString:@"-o"] || [flag isEqualToString:@"-primary-file"] || flag.length > 200) continue;
        [arguments addObject:flag];
    }
    NSString *bridging = config[@"swiftBridgingHeader"];
    if ([bridging isKindOfClass:NSString.class] && bridging.length && !bridging.isAbsolutePath) {
        NSString *header = [projectDirectory stringByAppendingPathComponent:bridging].stringByStandardizingPath;
        if ([NSFileManager.defaultManager fileExistsAtPath:header]) {
            [arguments addObjectsFromArray:@[@"-import-objc-header", header]];
        } else if (message) {
            *message = [@"Swift 桥接头文件不存在：" stringByAppendingString:bridging];
            return nil;
        }
    }
    return arguments;
}

NSArray<NSString *> *TMCSwiftLinkArguments(NSArray<NSString *> *arguments, TMCSwiftToolchain *toolchain, NSString *sdk) {
    NSMutableArray<NSString *> *link = [arguments mutableCopy];
    NSMutableArray<NSString *> *search = [NSMutableArray new];
    if (toolchain.runtimeDirectory) [search addObject:toolchain.runtimeDirectory];
    NSString *sdkSwift = [sdk stringByAppendingPathComponent:@"usr/lib/swift"];
    if (SwiftDirectoryExists(sdkSwift)) [search addObject:sdkSwift];
    for (NSString *path in search) [link addObjectsFromArray:@[@"-L", path]];
    // iOS 12.2 起 Swift 运行库位于系统 /usr/lib/swift；插件只带自己的代码。
    if (![link containsObject:@"/usr/lib/swift"]) [link addObjectsFromArray:@[@"-rpath", @"/usr/lib/swift"]];
    return link;
}
