#import <Foundation/Foundation.h>
#import "../Vendor/libarchive-headers/archive.h"
#import "../Vendor/libarchive-headers/archive_entry.h"

static NSError *TMCAppPackageError(NSString *message) {
    return [NSError errorWithDomain:@"Compiler" code:9 userInfo:@{NSLocalizedDescriptionKey:message}];
}

static BOOL TMCAssembleAppBundle(NSString *executablePath, NSString *appDirectory, NSString *projectDirectory, NSDictionary *config, NSString *product, NSString *minimum, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:appDirectory error:nil];
    if (![fm createDirectoryAtPath:appDirectory withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *exeDestination = [appDirectory stringByAppendingPathComponent:product];
    if (![fm copyItemAtPath:executablePath toPath:exeDestination error:error]) return NO;
    [fm setAttributes:@{NSFilePosixPermissions:@(0755)} ofItemAtPath:exeDestination error:nil];
    NSString *bundleID = [config[@"bundleId"] isKindOfClass:NSString.class] ? config[@"bundleId"] : nil;
    if (!bundleID.length) {
        NSMutableString *sanitized = [NSMutableString new];
        for (NSUInteger i = 0; i < product.length; i++) {
            unichar c = [product characterAtIndex:i];
            if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '.') [sanitized appendFormat:@"%c", (char)c];
        }
        bundleID = [@[@"com.example", sanitized.length ? sanitized.lowercaseString : @"app"] componentsJoinedByString:@"."];
    }
    NSMutableDictionary *info = [@{
        @"CFBundleDevelopmentRegion": @"en",
        @"CFBundleExecutable": product,
        @"CFBundleIdentifier": bundleID,
        @"CFBundleInfoDictionaryVersion": @"6.0",
        @"CFBundleName": product,
        @"CFBundleDisplayName": [config[@"displayName"] isKindOfClass:NSString.class] ? config[@"displayName"] : ([config[@"name"] isKindOfClass:NSString.class] ? config[@"name"] : product),
        @"CFBundlePackageType": @"APPL",
        @"CFBundleShortVersionString": [config[@"version"] isKindOfClass:NSString.class] ? config[@"version"] : @"1.0",
        @"CFBundleVersion": [config[@"buildNumber"] isKindOfClass:NSString.class] ? config[@"buildNumber"] : @"1",
        @"LSRequiresIPhoneOS": @YES,
        @"MinimumOSVersion": minimum ?: @"15.0",
        @"UIDeviceFamily": @[@1, @2],
        @"UIRequiredDeviceCapabilities": @[@"arm64"],
        @"UISupportedInterfaceOrientations": @[@"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"],
    } mutableCopy];
    NSString *customPath = [projectDirectory stringByAppendingPathComponent:@"AppInfo.plist"];
    NSDictionary *custom = [NSDictionary dictionaryWithContentsOfFile:customPath];
    if ([custom isKindOfClass:NSDictionary.class]) [info addEntriesFromDictionary:custom];
    info[@"CFBundleExecutable"] = product;
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!plist || ![plist writeToFile:[appDirectory stringByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:error]) return NO;
    if (![@"APPL????" writeToFile:[appDirectory stringByAppendingPathComponent:@"PkgInfo"] atomically:YES encoding:NSASCIIStringEncoding error:error]) return NO;
    NSString *resources = [projectDirectory stringByAppendingPathComponent:@"AppResources"];
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:resources isDirectory:&isDirectory] && isDirectory) {
        for (NSString *item in [fm contentsOfDirectoryAtPath:resources error:nil]) {
            [fm copyItemAtPath:[resources stringByAppendingPathComponent:item] toPath:[appDirectory stringByAppendingPathComponent:item] error:nil];
        }
    }
    return YES;
}

static BOOL TMCWriteIPAEntry(struct archive *writer, NSString *archivePath, NSString *filePath, BOOL directory, BOOL executable, NSError **error) {
    struct archive_entry *entry = archive_entry_new();
    archive_entry_set_pathname(entry, archivePath.UTF8String);
    archive_entry_set_mtime(entry, (time_t)NSDate.date.timeIntervalSince1970, 0);
    archive_entry_set_perm(entry, executable || directory ? 0755 : 0644);
    NSData *data = nil;
    if (directory) {
        archive_entry_set_filetype(entry, AE_IFDIR);
        archive_entry_set_size(entry, 0);
    } else {
        data = [NSData dataWithContentsOfFile:filePath];
        if (!data) { archive_entry_free(entry); if (error) *error = TMCAppPackageError([@"无法读取文件：" stringByAppendingString:filePath.lastPathComponent]); return NO; }
        archive_entry_set_filetype(entry, AE_IFREG);
        archive_entry_set_size(entry, (la_int64_t)data.length);
    }
    BOOL ok = archive_write_header(writer, entry) == ARCHIVE_OK;
    if (ok && data.length) ok = archive_write_data(writer, data.bytes, data.length) == (la_ssize_t)data.length;
    if (ok) ok = archive_write_finish_entry(writer) == ARCHIVE_OK;
    archive_entry_free(entry);
    if (!ok && error) *error = TMCAppPackageError(@"IPA 写入失败");
    return ok;
}

static BOOL TMCPackageIPA(NSString *appDirectory, NSString *ipaPath, NSError **error) {
    struct archive *writer = archive_write_new();
    if (!writer) { if (error) *error = TMCAppPackageError(@"IPA 打包器不可用"); return NO; }
    BOOL ok = archive_write_set_format_zip(writer) == ARCHIVE_OK;
    if (ok) { archive_write_set_format_option(writer, "zip", "compression", "deflate"); ok = archive_write_open_filename(writer, ipaPath.UTF8String) == ARCHIVE_OK; }
    NSString *appName = appDirectory.lastPathComponent;
    NSString *product = appName.stringByDeletingPathExtension;
    if (ok) ok = TMCWriteIPAEntry(writer, @"Payload/", nil, YES, NO, error);
    if (ok) ok = TMCWriteIPAEntry(writer, [[@"Payload/" stringByAppendingString:appName] stringByAppendingString:@"/"], nil, YES, NO, error);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:appDirectory];
    NSMutableArray<NSString *> *relativePaths = [NSMutableArray new];
    for (NSString *relative in enumerator) [relativePaths addObject:relative];
    [relativePaths sortUsingSelector:@selector(compare:)];
    for (NSString *relative in relativePaths) {
        if (!ok) break;
        NSString *full = [appDirectory stringByAppendingPathComponent:relative];
        BOOL isDirectory = NO;
        [fm fileExistsAtPath:full isDirectory:&isDirectory];
        NSString *archivePath = [[@"Payload/" stringByAppendingString:appName] stringByAppendingPathComponent:relative];
        if (isDirectory) archivePath = [archivePath stringByAppendingString:@"/"];
        ok = TMCWriteIPAEntry(writer, archivePath, full, isDirectory, [relative isEqual:product], error);
    }
    if (archive_write_close(writer) != ARCHIVE_OK) ok = NO;
    archive_write_free(writer);
    if (ok && ![fm fileExistsAtPath:ipaPath]) ok = NO;
    if (!ok && error && !*error) *error = TMCAppPackageError(@"IPA 打包失败");
    return ok;
}
