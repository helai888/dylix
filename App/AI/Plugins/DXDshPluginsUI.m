#import "DXDshPlugin.h"
#import "../../DXTheme.h"
#import "../../ArchiveImport.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *DXDshStringValue(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

static NSString *DXDshLocalizedText(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = value;
        NSString *language = NSLocale.preferredLanguages.firstObject ?: @"en";
        NSString *key = [language hasPrefix:@"zh"] ? @"zh" : @"en";
        id picked = dict[key];
        if ([picked isKindOfClass:NSString.class]) return picked;
        for (NSString *fallbackKey in @[@"en", @"zh"]) {
            id fallback = dict[fallbackKey];
            if ([fallback isKindOfClass:NSString.class]) return fallback;
        }
        for (id any in dict.allValues) {
            if ([any isKindOfClass:NSString.class]) return any;
        }
    }
    return nil;
}

static NSString *DXDshItemLabel(NSDictionary *item) {
    NSString *label = DXDshLocalizedText(item[@"label"]);
    if (!label) label = DXDshLocalizedText(item[@"title"]);
    if (!label) label = DXDshLocalizedText(item[@"text"]);
    if (!label) label = DXDshStringValue(item[@"id"]);
    return label ?: @"";
}

static NSDictionary *DXDshContributes(DXDshPlugin *plugin) {
    NSDictionary *manifest = plugin.manifest;
    if (![manifest isKindOfClass:NSDictionary.class]) {
        id fallback = plugin.packageJSON[@"dshGo"];
        manifest = [fallback isKindOfClass:NSDictionary.class] ? fallback : nil;
    }
    id contributes = manifest[@"contributes"];
    return [contributes isKindOfClass:NSDictionary.class] ? contributes : nil;
}

static void DXDshPresentAlert(UIViewController *controller, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}

@interface DXDshLinkDownloader : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) void (^progress)(long long written, long long expected);
@property (nonatomic, copy) void (^finished)(NSURL *file, NSString *failure);
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, assign) BOOL aborted;
- (void)start:(NSURL *)url;
- (void)cancel;
@end

@implementation DXDshLinkDownloader

- (void)start:(NSURL *)url {
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
    config.timeoutIntervalForResource = 300;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    [request setValue:@"Dylix" forHTTPHeaderField:@"User-Agent"];
    [[self.session downloadTaskWithRequest:request] resume];
}

- (void)cancel {
    self.aborted = YES;
    [self.session invalidateAndCancel];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)written totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
    if (total > 150 * 1024 * 1024) {
        [task cancel];
        return;
    }
    if (self.progress) self.progress(total, expected);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if ([response isKindOfClass:NSHTTPURLResponse.class] && response.statusCode >= 400) {
        if (self.finished) self.finished(nil, [NSString stringWithFormat:@"下载失败（HTTP %ld）", (long)response.statusCode]);
        return;
    }
    NSURL *dest = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"DXDshDownload-" stringByAppendingString:NSUUID.UUID.UUIDString]]];
    NSError *error = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:dest error:&error]) {
        if (self.finished) self.finished(nil, error.localizedDescription ?: @"保存下载文件失败");
        return;
    }
    if (self.finished) self.finished(dest, nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!error || self.aborted) return;
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if ([response isKindOfClass:NSHTTPURLResponse.class] && response.statusCode >= 400) return;
    if (!self.finished) return;
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
        self.finished(nil, @"文件太大（超过 150 MB），请改用插件子目录链接或 zip 直链");
    } else {
        self.finished(nil, error.localizedDescription ?: @"下载失败");
    }
}

@end

@interface DXDshPluginDetailController : UITableViewController
@property (nonatomic, strong) DXDshPlugin *plugin;
@property (nonatomic, copy) NSArray<NSString *> *sectionKinds;
@property (nonatomic, copy) NSArray<NSString *> *surfaces;
@property (nonatomic, copy) NSArray<NSDictionary *> *panels;
@property (nonatomic, copy) NSArray<NSString *> *wantsList;
- (instancetype)initWithPlugin:(DXDshPlugin *)plugin;
@end

@implementation DXDshPluginDetailController

- (instancetype)initWithPlugin:(DXDshPlugin *)plugin {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) _plugin = plugin;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.plugin.localizedTitle ?: self.plugin.name;
    DXStyleTableAsCards(self.tableView);
    [self rebuild];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(pluginsChanged:) name:DXDshPluginsDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)pluginsChanged:(NSNotification *)note {
    DXDshPlugin *fresh = [[DXDshPluginHost sharedHost] pluginNamed:self.plugin.name];
    if (fresh) self.plugin = fresh;
    self.title = self.plugin.localizedTitle ?: self.plugin.name;
    [self rebuild];
    [self.tableView reloadData];
}

- (void)rebuild {
    NSMutableArray<NSString *> *kinds = [NSMutableArray arrayWithObject:@"info"];
    NSDictionary *contributes = DXDshContributes(self.plugin);
    self.surfaces = [contributes.allKeys sortedArrayUsingSelector:@selector(compare:)];
    if (self.surfaces.count) [kinds addObject:@"contributions"];
    [kinds addObject:@"status"];
    self.panels = [self.plugin itemsForSurface:@"panels"] ?: @[];
    if (self.panels.count) [kinds addObject:@"panels"];
    [kinds addObject:@"actions"];
    self.sectionKinds = kinds;
    self.wantsList = [self.plugin.wants.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

- (NSString *)versionText {
    return DXDshStringValue(self.plugin.packageJSON[@"version"]) ?: @"—";
}

- (NSString *)directoryText {
    NSString *directory = self.plugin.directory ?: @"";
    return [directory containsString:@"/"] ? directory.lastPathComponent : directory;
}

- (NSString *)lastErrorText {
    return [[DXDshPluginHost sharedHost] lastErrorForPlugin:self.plugin];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sectionKinds.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSString *kind = self.sectionKinds[section];
    if ([kind isEqualToString:@"info"]) return @"信息";
    if ([kind isEqualToString:@"contributions"]) return @"贡献";
    if ([kind isEqualToString:@"status"]) return @"状态";
    if ([kind isEqualToString:@"panels"]) return @"面板";
    return @"操作";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSString *kind = self.sectionKinds[section];
    if ([kind isEqualToString:@"info"]) return 3 + (NSInteger)self.wantsList.count;
    if ([kind isEqualToString:@"contributions"]) return (NSInteger)self.surfaces.count;
    if ([kind isEqualToString:@"status"]) {
        NSInteger rows = 1;
        if (self.plugin.loadError.length) rows++;
        if (self.lastErrorText.length) rows++;
        return rows;
    }
    if ([kind isEqualToString:@"panels"]) return (NSInteger)self.panels.count;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *kind = self.sectionKinds[indexPath.section];
    if ([kind isEqualToString:@"info"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.textColor = DXLabelColor();
        cell.detailTextLabel.textColor = DXSecondaryLabelColor();
        if (indexPath.row == 0) {
            cell.textLabel.text = @"名称";
            cell.detailTextLabel.text = self.plugin.localizedTitle ?: self.plugin.name;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"版本";
            cell.detailTextLabel.text = self.versionText;
        } else if (indexPath.row == 2) {
            cell.textLabel.text = @"目录名";
            cell.detailTextLabel.text = self.directoryText;
        } else {
            cell.textLabel.text = @"声明读取";
            cell.detailTextLabel.text = self.wantsList[indexPath.row - 3];
        }
        return cell;
    }
    if ([kind isEqualToString:@"contributions"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        NSString *surface = self.surfaces[indexPath.row];
        NSArray<NSDictionary *> *items = [self.plugin itemsForSurface:surface] ?: @[];
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        for (NSDictionary *item in items) {
            NSString *label = DXDshItemLabel(item);
            if (label.length) [labels addObject:label];
        }
        cell.textLabel.text = surface;
        cell.textLabel.textColor = DXLabelColor();
        cell.detailTextLabel.text = labels.count ? [NSString stringWithFormat:@"%lu 项 · %@", (unsigned long)items.count, [labels componentsJoinedByString:@"、"]] : [NSString stringWithFormat:@"%lu 项", (unsigned long)items.count];
        cell.detailTextLabel.textColor = DXSecondaryLabelColor();
        return cell;
    }
    if ([kind isEqualToString:@"status"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        NSInteger row = indexPath.row;
        if (row == 0) {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = @"已启用";
            cell.textLabel.textColor = DXLabelColor();
            UISwitch *toggle = [[UISwitch alloc] init];
            toggle.on = self.plugin.enabled;
            toggle.onTintColor = DXBrandColor();
            [toggle addTarget:self action:@selector(enabledToggled:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            return cell;
        }
        row--;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.numberOfLines = 0;
        if (self.plugin.loadError.length) {
            if (row == 0) {
                cell.textLabel.text = self.plugin.loadError;
                cell.textLabel.textColor = UIColor.systemRedColor;
                return cell;
            }
            row--;
        }
        cell.textLabel.text = self.lastErrorText;
        cell.textLabel.textColor = UIColor.systemRedColor;
        return cell;
    }
    if ([kind isEqualToString:@"panels"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        NSDictionary *item = self.panels[indexPath.row];
        cell.textLabel.text = DXDshLocalizedText(item[@"title"]) ?: DXDshStringValue(item[@"id"]);
        cell.textLabel.textColor = DXLabelColor();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"重新加载此插件";
        cell.textLabel.textColor = DXBrandColor();
    } else {
        cell.textLabel.text = @"删除插件";
        cell.textLabel.textColor = UIColor.systemRedColor;
    }
    return cell;
}

- (void)enabledToggled:(UISwitch *)sender {
    [[DXDshPluginHost sharedHost] setEnabled:sender.on forPlugin:self.plugin];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *kind = self.sectionKinds[indexPath.section];
    if ([kind isEqualToString:@"panels"]) {
        NSDictionary *item = self.panels[indexPath.row];
        UIViewController *panel = DXDshPanelController(self.plugin, item, @{}, nil);
        if (panel) [self.navigationController pushViewController:panel animated:YES];
        return;
    }
    if (![kind isEqualToString:@"actions"]) return;
    if (indexPath.row == 0) {
        [[DXDshPluginHost sharedHost] reload];
        [self pluginsChanged:nil];
        return;
    }
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"删除插件" message:[NSString stringWithFormat:@"确定删除「%@」？", self.plugin.localizedTitle ?: self.plugin.name] preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if ([[DXDshPluginHost sharedHost] removePlugin:weakSelf.plugin error:&error]) {
            [weakSelf.navigationController popViewControllerAnimated:YES];
        } else {
            DXDshPresentAlert(weakSelf, @"删除失败", error.localizedDescription ?: @"未知错误");
        }
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

@end

@interface DXDshPluginsViewController : UITableViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) DXDshLinkDownloader *linkDownloader;
@end

@implementation DXDshPluginsViewController

- (DXDshPluginHost *)host {
    return [DXDshPluginHost sharedHost];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DSH 插件";
    DXStyleTableAsCards(self.tableView);
    [self.host reload];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(pluginsChanged:) name:DXDshPluginsDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)pluginsChanged:(NSNotification *)note {
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"已安装" : @"管理";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 1) return 2;
    NSUInteger count = self.host.plugins.count;
    return count ? (NSInteger)count : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = indexPath.row == 0 ? @"导入插件（文件夹、zip 或 tar.gz）" : @"从链接安装（GitHub / 直链）";
        cell.textLabel.textColor = DXBrandColor();
        return cell;
    }
    NSArray<DXDshPlugin *> *plugins = self.host.plugins;
    if (!plugins.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.numberOfLines = 0;
        cell.textLabel.text = @"还没有插件，点下方导入，或把插件文件夹放进 文件 App 的 Dylix/DylixPlugins";
        cell.textLabel.textColor = DXSecondaryLabelColor();
        return cell;
    }
    DXDshPlugin *plugin = plugins[indexPath.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = plugin.localizedTitle ?: plugin.name;
    cell.textLabel.textColor = DXLabelColor();
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (plugin.loadError.length) {
        cell.detailTextLabel.text = plugin.loadError;
        cell.detailTextLabel.textColor = UIColor.systemRedColor;
    } else {
        NSString *version = DXDshStringValue(plugin.packageJSON[@"version"]);
        cell.detailTextLabel.text = version.length ? [NSString stringWithFormat:@"%@ · %@", plugin.name, version] : plugin.name;
        cell.detailTextLabel.textColor = DXSecondaryLabelColor();
    }
    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = plugin.enabled;
    toggle.onTintColor = DXBrandColor();
    toggle.tag = indexPath.row;
    [toggle addTarget:self action:@selector(enabledToggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)enabledToggled:(UISwitch *)sender {
    NSArray<DXDshPlugin *> *plugins = self.host.plugins;
    if (sender.tag < 0 || (NSUInteger)sender.tag >= plugins.count) return;
    [self.host setEnabled:sender.on forPlugin:plugins[sender.tag]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        if (indexPath.row == 0) [self presentImporter];
        else [self presentLinkInstaller];
        return;
    }
    NSArray<DXDshPlugin *> *plugins = self.host.plugins;
    if (!plugins.count) return;
    DXDshPluginDetailController *detail = [[DXDshPluginDetailController alloc] initWithPlugin:plugins[indexPath.row]];
    [self.navigationController pushViewController:detail animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != 0) return nil;
    NSArray<DXDshPlugin *> *plugins = self.host.plugins;
    if (!plugins.count || indexPath.row >= (NSInteger)plugins.count) return nil;
    DXDshPlugin *plugin = plugins[indexPath.row];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"删除" handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        NSError *error = nil;
        BOOL ok = [weakSelf.host removePlugin:plugin error:&error];
        if (ok) {
            [weakSelf.tableView reloadData];
        } else {
            DXDshPresentAlert(weakSelf, @"删除失败", error.localizedDescription ?: @"未知错误");
        }
        completionHandler(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

- (void)presentImporter {
    NSArray<UTType *> *types = @[UTTypeFolder, UTTypeZIP, UTTypeArchive, [UTType typeWithIdentifier:@"public.gnu-zip-archive"]];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *importedName = nil;
    NSString *failure = [self importPluginFromURL:url importedName:&importedName];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (failure) {
        DXDshPresentAlert(self, @"导入失败", failure);
    } else {
        [self.host reload];
        [self.tableView reloadData];
        DXDshPresentAlert(self, @"导入完成", [NSString stringWithFormat:@"已导入「%@」", importedName ?: @""]);
    }
}

- (NSString *)importPluginFromURL:(NSURL *)url importedName:(NSString **)importedName {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSNumber *isDirectory = nil;
    [url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
    NSURL *searchRoot = url;
    NSURL *tempRoot = nil;
    if (!isDirectory.boolValue) {
        tempRoot = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"DXDshImport-" stringByAppendingString:NSUUID.UUID.UUIDString]]];
        NSURL *extracted = [tempRoot URLByAppendingPathComponent:@"extracted"];
        NSError *error = nil;
        if (![fm createDirectoryAtURL:tempRoot withIntermediateDirectories:YES attributes:nil error:&error]) {
            return error.localizedDescription ?: @"无法创建临时目录";
        }
        if (!TMCExtractArchive(url, extracted, nil, nil, nil, &error)) {
            NSString *message = error.localizedDescription ?: @"解压失败";
            [fm removeItemAtURL:tempRoot error:nil];
            return message;
        }
        searchRoot = extracted;
    }
    NSURL *packageDir = [self packageDirectoryIn:searchRoot];
    if (!packageDir) {
        if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
        return @"所选内容里没有找到 package.json";
    }
    NSData *data = [NSData dataWithContentsOfURL:[packageDir URLByAppendingPathComponent:@"package.json"]];
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *name = [json isKindOfClass:NSDictionary.class] ? DXDshStringValue(json[@"name"]) : nil;
    if (!name.length) {
        if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
        return @"package.json 缺少 name 字段";
    }
    if ([name containsString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."]) {
        if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
        return @"package.json 的 name 不合法";
    }
    NSString *root = [self.host pluginsRoot];
    NSError *error = nil;
    if (![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:&error]) {
        if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
        return error.localizedDescription ?: @"无法创建插件目录";
    }
    NSURL *destination = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:name]];
    [fm removeItemAtURL:destination error:nil];
    if (![fm copyItemAtURL:packageDir toURL:destination error:&error]) {
        NSString *message = error.localizedDescription ?: @"拷贝插件失败";
        if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
        return message;
    }
    if (tempRoot) [fm removeItemAtURL:tempRoot error:nil];
    if (importedName) *importedName = name;
    return nil;
}

- (NSURL *)packageDirectoryIn:(NSURL *)root {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:[[root URLByAppendingPathComponent:@"package.json"] path]]) return root;
    NSArray<NSURL *> *children = [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSURL *only = nil;
    NSUInteger directories = 0;
    for (NSURL *child in children) {
        NSNumber *isDirectory = nil;
        [child getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue) {
            directories++;
            only = child;
        }
    }
    if (directories == 1 && only && [fm fileExistsAtPath:[[only URLByAppendingPathComponent:@"package.json"] path]]) return only;
    return nil;
}

- (void)presentLinkInstaller {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"从链接安装" message:@"粘贴 GitHub 仓库链接（可带 /tree/分支/子目录），或 zip / tar.gz 直链" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://github.com/作者/仓库";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"安装" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf installFromLinkText:alert.textFields.firstObject.text];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)installFromLinkText:(NSString *)text {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return;
    if (![trimmed containsString:@"://"]) trimmed = [@"https://" stringByAppendingString:trimmed];
    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url) {
        DXDshPresentAlert(self, @"链接无效", @"没有解析出有效的网址");
        return;
    }
    NSURL *downloadURL = nil;
    NSString *subpath = nil;
    NSString *path = url.path ?: @"";
    NSString *ext = path.pathExtension.lowercaseString;
    BOOL archive = [ext isEqualToString:@"zip"] || [ext isEqualToString:@"tgz"] || [path.lowercaseString hasSuffix:@".tar.gz"] || [ext isEqualToString:@"tar"];
    if (archive) {
        downloadURL = url;
    } else if ([url.host.lowercaseString isEqualToString:@"github.com"]) {
        NSMutableArray<NSString *> *clean = [NSMutableArray new];
        for (NSString *part in [path componentsSeparatedByString:@"/"]) if (part.length) [clean addObject:part];
        if (clean.count < 2) {
            DXDshPresentAlert(self, @"链接不支持", @"GitHub 链接需要是 github.com/作者/仓库 的形式");
            return;
        }
        NSString *owner = clean[0];
        NSString *repo = clean[1];
        if ([repo hasSuffix:@".git"]) repo = [repo substringToIndex:repo.length - 4];
        NSString *ref = nil;
        if (clean.count >= 4 && [clean[2] isEqualToString:@"tree"]) {
            ref = clean[3];
            if (clean.count > 4) subpath = [[clean subarrayWithRange:NSMakeRange(4, clean.count - 4)] componentsJoinedByString:@"/"];
        }
        NSString *endpoint = ref ? [NSString stringWithFormat:@"/repos/%@/%@/zipball/%@", owner, repo, [ref stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]] : [NSString stringWithFormat:@"/repos/%@/%@/zipball", owner, repo];
        downloadURL = [NSURL URLWithString:[@"https://api.github.com" stringByAppendingString:endpoint]];
    }
    if (!downloadURL) {
        DXDshPresentAlert(self, @"链接不支持", @"只支持 GitHub 仓库链接和 zip / tar.gz 直链");
        return;
    }
    [self downloadAndInstall:downloadURL subpath:subpath];
}

- (void)downloadAndInstall:(NSURL *)url subpath:(NSString *)subpath {
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"正在下载" message:@"…" preferredStyle:UIAlertControllerStyleAlert];
    DXDshLinkDownloader *downloader = [DXDshLinkDownloader new];
    self.linkDownloader = downloader;
    __weak typeof(self) weakSelf = self;
    [progress addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [downloader cancel];
        weakSelf.linkDownloader = nil;
    }]];
    downloader.progress = ^(long long written, long long expected) {
        dispatch_async(dispatch_get_main_queue(), ^{
            progress.message = expected > 0 ? [NSString stringWithFormat:@"%.1f / %.1f MB", written / 1048576.0, expected / 1048576.0] : [NSString stringWithFormat:@"%.1f MB", written / 1048576.0];
        });
    };
    downloader.finished = ^(NSURL *file, NSString *failure) {
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.linkDownloader = nil;
            [progress dismissViewControllerAnimated:YES completion:^{
                if (failure) {
                    DXDshPresentAlert(weakSelf, @"安装失败", failure);
                    return;
                }
                [weakSelf installDownloadedArchive:file subpath:subpath];
            }];
        });
    };
    [self presentViewController:progress animated:YES completion:^{
        [downloader start:url];
    }];
}

- (void)installDownloadedArchive:(NSURL *)file subpath:(NSString *)subpath {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *tempRoot = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"DXDshImport-" stringByAppendingString:NSUUID.UUID.UUIDString]]];
    NSURL *extracted = [tempRoot URLByAppendingPathComponent:@"extracted"];
    NSError *error = nil;
    if (![fm createDirectoryAtURL:tempRoot withIntermediateDirectories:YES attributes:nil error:&error]) {
        [fm removeItemAtURL:file error:nil];
        DXDshPresentAlert(self, @"安装失败", error.localizedDescription ?: @"无法创建临时目录");
        return;
    }
    if (!TMCExtractArchive(file, extracted, nil, nil, nil, &error)) {
        NSString *message = error.localizedDescription ?: @"下载的文件解压失败";
        [fm removeItemAtURL:tempRoot error:nil];
        [fm removeItemAtURL:file error:nil];
        DXDshPresentAlert(self, @"安装失败", message);
        return;
    }
    [fm removeItemAtURL:file error:nil];
    NSURL *packageDir = [self packageDirectoryDeepIn:extracted subpath:subpath];
    if (!packageDir) {
        [fm removeItemAtURL:tempRoot error:nil];
        DXDshPresentAlert(self, @"安装失败", @"下载内容里没有找到 DSH 插件（缺带 dshGo 清单的 package.json）");
        return;
    }
    NSString *importedName = nil;
    NSString *failure = [self importPluginFromURL:packageDir importedName:&importedName];
    [fm removeItemAtURL:tempRoot error:nil];
    if (failure) {
        DXDshPresentAlert(self, @"安装失败", failure);
    } else {
        [self.host reload];
        [self.tableView reloadData];
        DXDshPresentAlert(self, @"安装完成", [NSString stringWithFormat:@"已安装「%@」", importedName ?: @""]);
    }
}

- (NSURL *)packageDirectoryDeepIn:(NSURL *)root subpath:(NSString *)subpath {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (subpath.length) {
        NSArray<NSURL *> *children = [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
        for (NSURL *child in children) {
            NSNumber *isDirectory = nil;
            [child getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
            if (!isDirectory.boolValue) continue;
            NSURL *candidate = [child URLByAppendingPathComponent:subpath];
            if ([fm fileExistsAtPath:[[candidate URLByAppendingPathComponent:@"package.json"] path]]) return candidate;
        }
        NSURL *direct = [root URLByAppendingPathComponent:subpath];
        if ([fm fileExistsAtPath:[[direct URLByAppendingPathComponent:@"package.json"] path]]) return direct;
    }
    NSURL *shallow = [self packageDirectoryIn:root];
    if (shallow) return shallow;
    NSMutableArray<NSURL *> *queue = [NSMutableArray arrayWithObject:root];
    NSURL *best = nil;
    NSUInteger bestDepth = NSUIntegerMax;
    while (queue.count) {
        NSURL *dir = queue.firstObject;
        [queue removeObjectAtIndex:0];
        NSUInteger depth = dir.pathComponents.count - root.pathComponents.count;
        if (depth > 4) continue;
        NSArray<NSURL *> *children = [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
        for (NSURL *child in children) {
            NSNumber *isDirectory = nil;
            [child getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
            if (!isDirectory.boolValue) continue;
            [queue addObject:child];
            NSData *data = [NSData dataWithContentsOfURL:[child URLByAppendingPathComponent:@"package.json"]];
            NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([json isKindOfClass:NSDictionary.class] && [json[@"dshGo"] isKindOfClass:NSDictionary.class] && depth + 1 < bestDepth) {
                best = child;
                bestDepth = depth + 1;
            }
        }
    }
    return best;
}

@end

UIViewController *DXDshPluginsController(void) {
    return [[DXDshPluginsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
}
