#import <Foundation/Foundation.h>
@class TMCSwiftToolchain;

// Swift 源码识别与命令行拼装。这里只做纯计算，方便 tests/SwiftBuildCLI.m 在
// macOS 上直接对照真实 swiftc 的参数行为，不触碰文件系统以外的状态。

BOOL TMCIsSwiftSource(NSString *path);

// 产品名 → Swift 模块名：只保留 ASCII 字母、数字与下划线，数字开头补 M。
NSString *TMCSwiftModuleName(NSString *product);

// 所选 SDK 是否带 Swift 标准库模块（usr/lib/swift/*.swiftmodule）。
BOOL TMCSwiftSDKIsReady(NSString *sdk);

// -Onone / -O / -Osize，与项目的 optimization 设置保持一致。
NSString *TMCSwiftOptimizationFlag(NSString *optimization);

// 单个 .swift 文件的编译命令（swiftc -frontend，进程内一次编译一个文件）。
// 缺工具链或 SDK 时返回 nil，message 给出可直接展示的原因。
NSArray<NSString *> *TMCSwiftCompileArguments(TMCSwiftToolchain *toolchain, NSString *sdk, NSString *cpu,
                                              NSString *minimum, NSString *moduleName, NSString *source,
                                              NSString *object, NSDictionary *config, NSString *projectDirectory,
                                              NSString **message);

// 在已有链接命令上补 Swift 运行库搜索路径与 @rpath。
NSArray<NSString *> *TMCSwiftLinkArguments(NSArray<NSString *> *arguments, TMCSwiftToolchain *toolchain, NSString *sdk);

// 供构建失败提示与设置界面复用的说明文字。
NSString *TMCSwiftToolchainSummary(TMCSwiftToolchain *toolchain);
