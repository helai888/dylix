#import <Foundation/Foundation.h>

extern NSString *const TMCSwiftToolchainErrorDomain;

typedef NS_ENUM(NSInteger, TMCSwiftToolchainErrorCode) {
    TMCSwiftToolchainArchiveInvalid = 1,
    TMCSwiftToolchainLayoutInvalid = 2,
    TMCSwiftToolchainInstallFailed = 3,
};

// 一个可在设备本机使用的 Swift 工具链目录。Swift 的标准库模块与链接存根
// （usr/lib/swift/*.swiftmodule、libswiftCore.tbd）由所选 iOS SDK 提供，
// 因此这里只需要随包注入或用户导入的进程内编译器框架：
//
//   Frameworks/swiftc.framework/swiftc    进程内编译器（必需，必须已签名）
//   usr/lib/swift/iphoneos/...            可选：工具链自带的标准库模块
//   version.json                          可选：{"swiftVersion":"5.9","build":"..."}
//
// 与 Clang / LLD 一样，iOS 不允许启动外部可执行文件，编译器只能以框架形式
// dlopen 后在进程内调用入口函数。
@interface TMCSwiftToolchain : NSObject
@property(nonatomic,copy,readonly) NSString *root;
// 实际交给 dlopen 的 Mach-O 文件；不可用时为 nil。
@property(nonatomic,copy,readonly) NSString *frameworkPath;
// 工具链自带的标准库目录（usr/lib/swift/iphoneos 或 usr/lib/swift）；未自带时为 nil。
@property(nonatomic,copy,readonly) NSString *runtimeDirectory;
@property(nonatomic,copy,readonly) NSString *version;
// 缺失项的中文描述，用于设置界面和构建日志。
@property(nonatomic,copy,readonly) NSArray<NSString *> *missingComponents;
@property(nonatomic,readonly,getter=isUsable) BOOL usable;
@property(nonatomic,readonly,getter=isImported) BOOL imported;

+ (instancetype)toolchainAtRoot:(NSString *)root;
// 搜索顺序：App 包内 SwiftToolchain/ → 用户导入目录（较新者优先）。
+ (NSArray<NSString *> *)candidateRootsInBundle:(NSBundle *)bundle documents:(NSString *)documents;
+ (instancetype)locateInBundle:(NSBundle *)bundle documents:(NSString *)documents;
+ (NSString *)importedRootForDocuments:(NSString *)documents;
// 解压归档到私有目录并安装；失败时不留下半成品。
+ (instancetype)installArchiveAtURL:(NSURL *)url documents:(NSString *)documents error:(NSError **)error;
+ (BOOL)removeImportedToolchainInDocuments:(NSString *)documents error:(NSError **)error;
+ (NSString *)installHint;
@end

// 构建线程与工具分发共用的 Documents 目录。
NSString *TMCSwiftDocumentsDirectory(void);
