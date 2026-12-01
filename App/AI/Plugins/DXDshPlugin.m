#import "DXDshPlugin.h"
#import <JavaScriptCore/JavaScriptCore.h>

NSString * const DXDshPluginsDidChangeNotification = @"DXDshPluginsDidChange";

static NSDictionary *DXDshSurfaceCaps(void) {
    static NSDictionary *caps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        caps = @{@"composer.actions": @2,
                 @"message.actions": @2,
                 @"composer.strip": @1,
                 @"panels": @4,
                 @"composer.tools": @2,
                 @"session.actions": @2,
                 @"turn.note": @1};
    });
    return caps;
}

static NSString *DXDshTrim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *DXDshQuotedPath(NSString *p) {
    NSString *e = [[p stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    return [NSString stringWithFormat:@"'%@'", e];
}

static NSString *DXDshJSLiteral(NSString *s) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:@[s ?: @""] options:0 error:nil];
    NSString *json = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"\"\"";
    if (json.length < 2) return @"\"\"";
    return [json substringWithRange:NSMakeRange(1, json.length - 2)];
}

static void DXDshApplyReplacements(NSMutableString *src, NSRegularExpression *re, NSString * (^block)(NSArray<NSString *> *groups)) {
    NSArray<NSTextCheckingResult *> *matches = [re matchesInString:src options:0 range:NSMakeRange(0, src.length)];
    for (NSTextCheckingResult *m in [matches reverseObjectEnumerator]) {
        NSMutableArray<NSString *> *groups = [NSMutableArray array];
        for (NSUInteger i = 0; i < m.numberOfRanges; i++) {
            NSRange r = [m rangeAtIndex:i];
            [groups addObject:(r.location == NSNotFound ? @"" : [src substringWithRange:r])];
        }
        NSString *rep = block(groups);
        [src replaceCharactersInRange:m.range withString:(rep ?: @"")];
    }
}

static NSString *DXDshImportReplacement(NSString *clause, NSString *path) {
    NSString *req = [NSString stringWithFormat:@"require(%@)", DXDshQuotedPath(path)];
    NSMutableArray<NSString *> *stmts = [NSMutableArray array];
    NSString *rest = clause;
    NSString *named = nil;
    NSRange open = [clause rangeOfString:@"{"];
    if (open.location != NSNotFound) {
        NSRange close = [clause rangeOfString:@"}" options:NSBackwardsSearch];
        if (close.location != NSNotFound && close.location > open.location) {
            named = [clause substringWithRange:NSMakeRange(open.location + 1, close.location - open.location - 1)];
            rest = [[clause substringToIndex:open.location] stringByAppendingString:[clause substringFromIndex:close.location + 1]];
        }
    }
    rest = DXDshTrim(rest);
    while ([rest hasSuffix:@","]) {
        rest = DXDshTrim([rest substringToIndex:rest.length - 1]);
    }
    if (rest.length) {
        for (NSString *rawPart in [rest componentsSeparatedByString:@","]) {
            NSString *part = DXDshTrim(rawPart);
            if (!part.length) continue;
            if ([part hasPrefix:@"*"]) {
                NSString *ns = DXDshTrim([part substringFromIndex:1]);
                if ([ns hasPrefix:@"as"]) ns = DXDshTrim([ns substringFromIndex:2]);
                [stmts addObject:[NSString stringWithFormat:@"const %@ = %@;", ns, req]];
            } else {
                [stmts addObject:[NSString stringWithFormat:@"const %@ = %@.default;", part, req]];
            }
        }
    }
    if (named) {
        NSMutableArray<NSString *> *fields = [NSMutableArray array];
        for (NSString *rawItem in [named componentsSeparatedByString:@","]) {
            NSString *item = DXDshTrim(rawItem);
            if (!item.length) continue;
            NSArray<NSString *> *asParts = [item componentsSeparatedByString:@" as "];
            if (asParts.count == 2) {
                [fields addObject:[NSString stringWithFormat:@"%@: %@", DXDshTrim(asParts[0]), DXDshTrim(asParts[1])]];
            } else {
                [fields addObject:item];
            }
        }
        if (fields.count) {
            [stmts addObject:[NSString stringWithFormat:@"const { %@ } = %@;", [fields componentsJoinedByString:@", "], req]];
        }
    }
    if (!stmts.count) {
        [stmts addObject:[NSString stringWithFormat:@"%@;", req]];
    }
    return [stmts componentsJoinedByString:@" "];
}

static NSString *DXDshTransformModule(NSString *source) {
    NSMutableString *src = [source mutableCopy];
    NSMutableArray<NSString *> *exportNames = [NSMutableArray array];
    NSRegularExpression *declRe = [NSRegularExpression regularExpressionWithPattern:@"export\\s+(?:async\\s+)?(function|class|const|let|var)\\s+([A-Za-z_$][A-Za-z0-9_$]*)" options:0 error:nil];
    for (NSTextCheckingResult *m in [declRe matchesInString:src options:0 range:NSMakeRange(0, src.length)]) {
        NSString *n = [src substringWithRange:[m rangeAtIndex:2]];
        if (![exportNames containsObject:n]) [exportNames addObject:n];
    }
    NSRegularExpression *impRe = [NSRegularExpression regularExpressionWithPattern:@"import\\s+([\\s\\S]*?)\\s+from\\s+(['\"])([^'\"]*)\\2\\s*;?" options:0 error:nil];
    DXDshApplyReplacements(src, impRe, ^NSString *(NSArray<NSString *> *groups) {
        return DXDshImportReplacement(groups[1], groups[3]);
    });
    NSRegularExpression *sideRe = [NSRegularExpression regularExpressionWithPattern:@"import\\s+(['\"])([^'\"]*)\\1\\s*;?" options:0 error:nil];
    DXDshApplyReplacements(src, sideRe, ^NSString *(NSArray<NSString *> *groups) {
        return [NSString stringWithFormat:@"require(%@);", DXDshQuotedPath(groups[2])];
    });
    NSRegularExpression *listRe = [NSRegularExpression regularExpressionWithPattern:@"export\\s*\\{([^}]*)\\}\\s*(?:from\\s+(['\"])([^'\"]*)\\2)?\\s*;?" options:0 error:nil];
    DXDshApplyReplacements(src, listRe, ^NSString *(NSArray<NSString *> *groups) {
        NSString *specs = groups[1];
        NSString *path = groups[3];
        NSMutableArray<NSString *> *stmts = [NSMutableArray array];
        for (NSString *rawItem in [specs componentsSeparatedByString:@","]) {
            NSString *item = DXDshTrim(rawItem);
            if (!item.length) continue;
            NSArray<NSString *> *asParts = [item componentsSeparatedByString:@" as "];
            NSString *local = (asParts.count == 2) ? DXDshTrim(asParts[0]) : item;
            NSString *exported = (asParts.count == 2) ? DXDshTrim(asParts[1]) : item;
            if (path.length) {
                [stmts addObject:[NSString stringWithFormat:@"__exports.%@ = require(%@).%@;", exported, DXDshQuotedPath(path), local]];
            } else {
                [stmts addObject:[NSString stringWithFormat:@"__exports.%@ = %@;", exported, local]];
            }
        }
        return [stmts componentsJoinedByString:@" "];
    });
    NSRegularExpression *starRe = [NSRegularExpression regularExpressionWithPattern:@"export\\s*\\*\\s*from\\s+(['\"])([^'\"]*)\\1\\s*;?" options:0 error:nil];
    DXDshApplyReplacements(src, starRe, ^NSString *(NSArray<NSString *> *groups) {
        return [NSString stringWithFormat:@"Object.assign(__exports, require(%@));", DXDshQuotedPath(groups[2])];
    });
    NSRegularExpression *defRe = [NSRegularExpression regularExpressionWithPattern:@"export\\s+default\\s+" options:0 error:nil];
    [defRe replaceMatchesInString:src options:0 range:NSMakeRange(0, src.length) withTemplate:@"__exports.default = "];
    NSRegularExpression *stripRe = [NSRegularExpression regularExpressionWithPattern:@"export\\s+((?:async\\s+)?(?:function|class|const|let|var)\\s+)" options:0 error:nil];
    NSString *stripped = [stripRe stringByReplacingMatchesInString:src options:0 range:NSMakeRange(0, src.length) withTemplate:@"$1"];
    src = [stripped mutableCopy];
    NSMutableString *tail = [NSMutableString stringWithString:@"\n"];
    for (NSString *n in exportNames) {
        [tail appendFormat:@"__exports.%@ = %@;\n", n, n];
    }
    [src appendString:tail];
    return src;
}

static NSString *DXDshPreludeJS(void) {
    return @"function __dshArgs(a){ var parts=[]; for (var i=0;i<a.length;i++){ var x=a[i]; if (typeof x==='string') parts.push(x); else { try { parts.push(JSON.stringify(x)); } catch(e){ parts.push(String(x)); } } } return parts.join(' '); }\n"
    "globalThis.__dshRegistry = { on:{}, strip:{}, panel:{}, turnNote:{} };\n"
    "globalThis.__dshIsFn = function(x){ return typeof x === 'function'; };\n"
    "globalThis.__dshIsThenable = function(x){ return !!x && (typeof x === 'object' || typeof x === 'function') && typeof x.then === 'function'; };\n"
    "globalThis.console = { log: function(){ __dshLog(__dshArgs(arguments)); }, error: function(){ __dshLog(__dshArgs(arguments)); }, warn: function(){ __dshLog(__dshArgs(arguments)); } };\n"
    "globalThis.setTimeout = function(fn, ms){ return __dshTimer(false, ms || 0, fn); };\n"
    "globalThis.setInterval = function(fn, ms){ return __dshTimer(true, ms || 0, fn); };\n"
    "globalThis.clearTimeout = function(id){ __dshTimerClear(id); };\n"
    "globalThis.clearInterval = function(id){ __dshTimerClear(id); };\n"
    "globalThis.fetch = function(url, opts){ return new Promise(function(resolve, reject){ __dshFetch(String(url), JSON.stringify(opts || {}), function(respJSON){ var r; try { r = JSON.parse(respJSON); } catch(e){ reject(e); return; } resolve({ status: r.status, ok: r.status >= 200 && r.status < 300, headers: r.headers || {}, text: function(){ return Promise.resolve(r.body || ''); }, json: function(){ return Promise.resolve(JSON.parse(r.body || 'null')); } }); }, function(msg){ reject(new Error(msg)); }); }); };\n"
    "var __dshCache = {};\n"
    "function __dshMakeRequire(dir){ return function(p){ return __dshRequire(p, dir); }; }\n"
    "function __dshRequire(path, dir){ var abs = __dshResolve(path, dir); if (abs === '') return {}; if (!abs) throw new Error('module not found: ' + path); if (Object.prototype.hasOwnProperty.call(__dshCache, abs)) return __dshCache[abs]; var src = __dshModuleSource(abs); if (!src) throw new Error('module unreadable: ' + path); var fn = eval(src); var exports = {}; __dshCache[abs] = exports; var idx = abs.lastIndexOf('/'); var mdir = idx >= 0 ? abs.substring(0, idx) : dir; fn(exports, mdir, __dshMakeRequire(mdir)); return exports; }\n"
    "globalThis.require = function(p){ return __dshRequire(p, globalThis.__dshRootDir); };\n"
    "globalThis.__dshMakeCtx = function(){ var api = { on: function(id, fn){ __dshRegistry.on[id] = fn; }, strip: function(id, fn){ __dshRegistry.strip[id] = fn; }, panel: function(id, def){ __dshRegistry.panel[id] = def; }, turnNote: function(id, fn){ __dshRegistry.turnNote[id] = fn; }, media: function(){}, micro: function(){}, onCapability: function(){}, readPickedFile: function(){ throw new Error('readPickedFile not supported'); } }; return { dshGo: api, inject: function(deps, fn){ if (deps && deps.indexOf('dshGo') >= 0) fn(__dshMakeCtx()); } }; };\n";
}

static NSDictionary *DXDshNormalizeEffects(id obj) {
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        if ([d[@"pending"] isKindOfClass:[NSDictionary class]]) return nil;
        id eff = d[@"effects"];
        if ([eff isKindOfClass:[NSArray class]]) {
            NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
            for (id it in (NSArray *)eff) {
                if ([it isKindOfClass:[NSDictionary class]]) [items addObject:it];
            }
            return @{@"effects": items};
        }
        return @{@"effects": @[d]};
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
        for (id it in (NSArray *)obj) {
            if ([it isKindOfClass:[NSDictionary class]]) [items addObject:it];
        }
        if (!items.count) return nil;
        return @{@"effects": items};
    }
    return nil;
}

static void DXDshCompleteOnMain(void (^completion)(NSDictionary * _Nullable), NSDictionary * _Nullable effects) {
    if (!completion) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(effects);
    });
}

@implementation DXDshPlugin

- (nullable NSString *)localizedTitle {
    id title = self.manifest[@"title"];
    if ([title isKindOfClass:[NSString class]]) return title;
    if ([title isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)title;
        NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"en";
        NSString *key = [lang hasPrefix:@"zh"] ? @"zh" : @"en";
        NSString *other = [key isEqualToString:@"zh"] ? @"en" : @"zh";
        NSString *v = d[key];
        if (![v isKindOfClass:[NSString class]] || ![v length]) v = d[other];
        if (![v isKindOfClass:[NSString class]] || ![v length]) {
            for (id any in [d allValues]) {
                if ([any isKindOfClass:[NSString class]] && [any length]) { v = any; break; }
            }
        }
        return [v isKindOfClass:[NSString class]] ? v : nil;
    }
    return nil;
}

- (nullable NSString *)iconName {
    id icon = self.manifest[@"icon"];
    return [icon isKindOfClass:[NSString class]] ? icon : nil;
}

- (NSSet<NSString *> *)wants {
    id w = self.manifest[@"wants"];
    NSMutableSet<NSString *> *set = [NSMutableSet set];
    if ([w isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)w) {
            if ([item isKindOfClass:[NSString class]]) [set addObject:item];
        }
    }
    return set;
}

- (NSArray<NSDictionary *> *)itemsForSurface:(NSString *)surface {
    id contrib = self.manifest[@"contributes"];
    if (![contrib isKindOfClass:[NSDictionary class]]) return @[];
    id items = ((NSDictionary *)contrib)[surface];
    if (![items isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id item in (NSArray *)items) {
        if ([item isKindOfClass:[NSDictionary class]]) [out addObject:item];
    }
    NSNumber *cap = DXDshSurfaceCaps()[surface];
    if (cap && (NSInteger)out.count > cap.integerValue) {
        return [out subarrayWithRange:NSMakeRange(0, (NSUInteger)cap.integerValue)];
    }
    return out;
}

- (nullable NSDictionary *)panelItemForID:(NSString *)panelID {
    if (!panelID) return nil;
    for (NSDictionary *item in [self itemsForSurface:@"panels"]) {
        id iid = item[@"id"];
        if ([iid isKindOfClass:[NSString class]] && [iid isEqualToString:panelID]) return item;
    }
    return nil;
}

@end

@interface DXDshPluginHost ()
- (void)recordError:(NSString *)error forPluginName:(NSString *)name;
@end

@interface DXDshRuntime : NSObject
@property (nonatomic, strong) DXDshPlugin *plugin;
@property (nonatomic, weak) DXDshPluginHost *host;
@property (nonatomic, strong) JSContext *context;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, assign) BOOL loaded;
@property (nonatomic, assign) BOOL loadFailed;
@property (nonatomic, strong) NSMutableArray<JSValue *> *subscriptionCancels;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, JSValue *> *timerCallbacks;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *timerSources;
@property (nonatomic, assign) NSInteger timerSeq;
- (instancetype)initWithPlugin:(DXDshPlugin *)plugin host:(DXDshPluginHost *)host;
- (BOOL)ensureLoaded;
- (void)teardown;
- (BOOL)isFunction:(JSValue *)value;
- (BOOL)isThenable:(JSValue *)value;
- (void)handleValue:(JSValue *)value
           onPending:(nullable void (^)(NSString *label))onPending
          completion:(void (^)(NSDictionary * _Nullable effects))completion;
@end

@implementation DXDshRuntime

- (instancetype)initWithPlugin:(DXDshPlugin *)plugin host:(DXDshPluginHost *)host {
    self = [super init];
    if (self) {
        _plugin = plugin;
        _host = host;
        NSString *label = [NSString stringWithFormat:@"com.dylix.dsh.%@", plugin.name ?: @"plugin"];
        _queue = dispatch_queue_create([label UTF8String], DISPATCH_QUEUE_SERIAL);
        _subscriptionCancels = [NSMutableArray array];
        _timerCallbacks = [NSMutableDictionary dictionary];
        _timerSources = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)isFunction:(JSValue *)value {
    if (!value || [value isUndefined] || [value isNull]) return NO;
    JSValue *helper = self.context[@"__dshIsFn"];
    if (!helper || [helper isUndefined] || [helper isNull]) return NO;
    return [[helper callWithArguments:@[value]] toBool];
}

- (BOOL)isThenable:(JSValue *)value {
    if (!value || [value isUndefined] || [value isNull]) return NO;
    JSValue *helper = self.context[@"__dshIsThenable"];
    if (!helper || [helper isUndefined] || [helper isNull]) return NO;
    return [[helper callWithArguments:@[value]] toBool];
}

- (NSString *)resolvePath:(NSString *)path fromDir:(NSString *)dir {
    if (![path isKindOfClass:[NSString class]] || !path.length) return nil;
    if (![path hasPrefix:@"."] && ![path hasPrefix:@"/"]) return @"";
    NSString *root = [self.plugin.directory stringByStandardizingPath];
    NSString *base = [path hasPrefix:@"/"] ? path : [dir stringByAppendingPathComponent:path];
    base = [base stringByStandardizingPath];
    if (![base isEqualToString:root] && ![base hasPrefix:[root stringByAppendingString:@"/"]]) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[base, [base stringByAppendingString:@".js"], [base stringByAppendingPathComponent:@"index.js"]];
    for (NSString *cand in candidates) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:cand isDirectory:&isDir] && !isDir) return cand;
    }
    return nil;
}

- (NSString *)moduleSourceAtPath:(NSString *)absPath {
    if (![absPath isKindOfClass:[NSString class]]) return nil;
    NSString *root = [self.plugin.directory stringByStandardizingPath];
    NSString *p = [absPath stringByStandardizingPath];
    if (![p hasPrefix:[root stringByAppendingString:@"/"]]) return nil;
    NSString *source = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
    if (!source) return nil;
    NSString *body = DXDshTransformModule(source);
    return [NSString stringWithFormat:@"(function(__exports, __dir, require){ 'use strict';\n%@\n})", body];
}

- (NSNumber *)startTimerRepeat:(BOOL)repeat interval:(double)ms callback:(JSValue *)cb {
    NSInteger tid = ++self.timerSeq;
    NSNumber *key = @(tid);
    if (cb) self.timerCallbacks[key] = cb;
    __weak typeof(self) weakSelf = self;
    if (repeat) {
        dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.queue);
        uint64_t interval = (uint64_t)MAX(ms, 1.0) * (uint64_t)NSEC_PER_MSEC;
        dispatch_source_set_timer(src, dispatch_time(DISPATCH_TIME_NOW, (int64_t)interval), interval, interval / 10);
        dispatch_source_set_event_handler(src, ^{
            JSValue *f = weakSelf.timerCallbacks[key];
            if (f) [f callWithArguments:@[]];
        });
        self.timerSources[key] = src;
        dispatch_resume(src);
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(ms, 0.0) * (double)NSEC_PER_MSEC)), self.queue, ^{
            JSValue *f = weakSelf.timerCallbacks[key];
            [weakSelf.timerCallbacks removeObjectForKey:key];
            if (f) [f callWithArguments:@[]];
        });
    }
    return key;
}

- (void)clearTimer:(NSNumber *)tid {
    if (!tid) return;
    [self.timerCallbacks removeObjectForKey:tid];
    id src = self.timerSources[tid];
    if (src) {
        dispatch_source_cancel((dispatch_source_t)src);
        [self.timerSources removeObjectForKey:tid];
    }
}

- (void)callFetchError:(JSValue *)errCB message:(NSString *)message {
    dispatch_async(self.queue, ^{
        if (errCB) [errCB callWithArguments:@[message ?: @"fetch failed"]];
    });
}

- (void)fetchURL:(NSString *)urlString optsJSON:(NSString *)optsJSON ok:(JSValue *)okCB err:(JSValue *)errCB {
    NSURL *url = [NSURL URLWithString:urlString ?: @""];
    if (!url) {
        [self callFetchError:errCB message:@"invalid url"];
        return;
    }
    NSDictionary *opts = nil;
    if (optsJSON.length) {
        id parsed = [NSJSONSerialization JSONObjectWithData:[optsJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) opts = parsed;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    id method = opts[@"method"];
    request.HTTPMethod = [method isKindOfClass:[NSString class]] ? method : @"GET";
    id headers = opts[@"headers"];
    if ([headers isKindOfClass:[NSDictionary class]]) {
        for (NSString *k in (NSDictionary *)headers) {
            id v = ((NSDictionary *)headers)[k];
            if ([v isKindOfClass:[NSString class]]) [request setValue:v forHTTPHeaderField:k];
        }
    }
    id body = opts[@"body"];
    if ([body isKindOfClass:[NSString class]]) {
        request.HTTPBody = [(NSString *)body dataUsingEncoding:NSUTF8StringEncoding];
    } else if ([body isKindOfClass:[NSDictionary class]] || [body isKindOfClass:[NSArray class]]) {
        NSData *bd = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        if (bd) request.HTTPBody = bd;
    }
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        if (error) {
            [weakSelf callFetchError:errCB message:(error.localizedDescription ?: @"fetch failed")];
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSString *text = nil;
        if (data.length) text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSDictionary *payload = @{@"status": @(http ? http.statusCode : 0),
                                  @"headers": (http.allHeaderFields ?: @{}),
                                  @"body": (text ?: @"")};
        NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
        NSString *jsonString = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"{}";
        dispatch_async(weakSelf.queue, ^{
            if (okCB) [okCB callWithArguments:@[jsonString]];
        });
    }];
    [task resume];
}

- (void)installNativeBlocks {
    JSContext *ctx = self.context;
    __weak typeof(self) weakSelf = self;
    ctx[@"__dshLog"] = ^(NSString *msg) {
        NSLog(@"[dsh:%@] %@", weakSelf.plugin.name ?: @"plugin", msg ?: @"");
    };
    ctx[@"__dshResolve"] = ^NSString *(NSString *path, NSString *dir) {
        return [weakSelf resolvePath:path fromDir:dir];
    };
    ctx[@"__dshModuleSource"] = ^NSString *(NSString *absPath) {
        return [weakSelf moduleSourceAtPath:absPath];
    };
    ctx[@"__dshTimer"] = ^NSNumber *(BOOL repeat, double ms, JSValue *cb) {
        return [weakSelf startTimerRepeat:repeat interval:ms callback:cb];
    };
    ctx[@"__dshTimerClear"] = ^(NSNumber *tid) {
        [weakSelf clearTimer:tid];
    };
    ctx[@"__dshFetch"] = ^(NSString *url, NSString *optsJSON, JSValue *okCB, JSValue *errCB) {
        [weakSelf fetchURL:url optsJSON:optsJSON ok:okCB err:errCB];
    };
}

- (BOOL)ensureLoaded {
    if (self.loaded) return YES;
    if (self.loadFailed) return NO;
    JSContext *ctx = [[JSContext alloc] init];
    self.context = ctx;
    __weak typeof(self) weakSelf = self;
    ctx.exceptionHandler = ^(JSContext * _Nullable c, JSValue * _Nullable exception) {
        NSString *msg = [exception toString] ?: @"JS exception";
        [weakSelf.host recordError:msg forPluginName:weakSelf.plugin.name];
    };
    [self installNativeBlocks];
    [ctx evaluateScript:DXDshPreludeJS()];
    ctx[@"__dshRootDir"] = self.plugin.directory ?: @"";
    if (ctx.exception) { self.loadFailed = YES; return NO; }
    NSString *mainRel = self.plugin.packageJSON[@"main"];
    if (![mainRel isKindOfClass:[NSString class]] || !mainRel.length) mainRel = @"lib/index.js";
    NSString *entry = [@"./" stringByAppendingString:mainRel];
    NSString *call = [NSString stringWithFormat:@"__dshRequire(%@, %@)", DXDshJSLiteral(entry), DXDshJSLiteral(self.plugin.directory ?: @"")];
    JSValue *exports = [ctx evaluateScript:call];
    if (ctx.exception || !exports || [exports isUndefined] || [exports isNull]) { self.loadFailed = YES; return NO; }
    JSValue *apply = exports[@"apply"];
    if (apply && [self isFunction:apply]) {
        JSValue *ctxObj = [ctx evaluateScript:@"__dshMakeCtx()"];
        [apply callWithArguments:@[ctxObj]];
        if (ctx.exception) { self.loadFailed = YES; return NO; }
    }
    self.loaded = YES;
    return YES;
}

- (void)teardown {
    for (JSValue *cancel in [self.subscriptionCancels copy]) {
        [cancel callWithArguments:@[]];
    }
    [self.subscriptionCancels removeAllObjects];
    for (NSNumber *key in [self.timerSources allKeys]) {
        dispatch_source_cancel((dispatch_source_t)self.timerSources[key]);
    }
    [self.timerSources removeAllObjects];
    [self.timerCallbacks removeAllObjects];
    self.context = nil;
    self.loaded = NO;
    self.loadFailed = NO;
}

- (void)finishWith:(NSDictionary *)effects
             state:(NSMutableDictionary *)state
        completion:(void (^)(NSDictionary * _Nullable))completion {
    @synchronized (state) {
        if ([state[@"done"] boolValue]) return;
        state[@"done"] = @YES;
    }
    DXDshCompleteOnMain(completion, effects);
}

- (void)resolveValue:(JSValue *)value
               state:(NSMutableDictionary *)state
           onPending:(nullable void (^)(NSString *label))onPending
          completion:(void (^)(NSDictionary * _Nullable))completion {
    if (!value || [value isUndefined] || [value isNull]) {
        [self finishWith:nil state:state completion:completion];
        return;
    }
    if ([value isObject]) {
        JSValue *pending = value[@"pending"];
        JSValue *resultFn = value[@"result"];
        if (pending && [pending isObject] && resultFn && [self isFunction:resultFn]) {
            id pendingObj = [pending toObject];
            NSString *label = @"处理中";
            if ([pendingObj isKindOfClass:[NSDictionary class]]) {
                id l = ((NSDictionary *)pendingObj)[@"label"];
                if ([l isKindOfClass:[NSString class]] && [l length]) label = l;
            }
            if (onPending) {
                void (^op)(NSString *) = onPending;
                dispatch_async(dispatch_get_main_queue(), ^{ op(label); });
            }
            JSValue *signal = [JSValue valueWithObject:@{@"aborted": @NO} inContext:self.context];
            JSValue *ret = [resultFn callWithArguments:@[signal]];
            if (self.context.exception) {
                [self finishWith:nil state:state completion:completion];
                return;
            }
            [self resolveValue:ret state:state onPending:nil completion:completion];
            return;
        }
    }
    if ([self isThenable:value]) {
        __weak typeof(self) weakSelf = self;
        void (^okBlock)(JSValue *) = ^(JSValue *v) {
            [weakSelf resolveValue:v state:state onPending:onPending completion:completion];
        };
        void (^errBlock)(JSValue *) = ^(JSValue *e) {
            [weakSelf.host recordError:([e toString] ?: @"plugin promise rejected") forPluginName:weakSelf.plugin.name];
            [weakSelf finishWith:nil state:state completion:completion];
        };
        JSValue *thenFn = value[@"then"];
        [thenFn callWithArguments:@[okBlock, errBlock]];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), self.queue, ^{
            [weakSelf finishWith:@{@"effects": @[@{@"toast": @"插件处理超时"}]} state:state completion:completion];
        });
        return;
    }
    [self finishWith:DXDshNormalizeEffects([value toObject]) state:state completion:completion];
}

- (void)handleValue:(JSValue *)value
           onPending:(nullable void (^)(NSString *label))onPending
          completion:(void (^)(NSDictionary * _Nullable))completion {
    NSMutableDictionary *state = [@{@"done": @NO} mutableCopy];
    [self resolveValue:value state:state onPending:onPending completion:completion];
}

@end

@interface DXDshPluginHost ()
@property (nonatomic, strong) NSMutableArray<DXDshPlugin *> *pluginsInternal;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DXDshRuntime *> *runtimes;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *errors;
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@end

@implementation DXDshPluginHost

+ (instancetype)sharedHost {
    static DXDshPluginHost *host = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        host = [[DXDshPluginHost alloc] init];
    });
    return host;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pluginsInternal = [NSMutableArray array];
        _runtimes = [NSMutableDictionary dictionary];
        _errors = [NSMutableDictionary dictionary];
        _scanQueue = dispatch_queue_create("com.dylix.dsh.scan", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSArray<DXDshPlugin *> *)plugins {
    @synchronized (self) {
        return [self.pluginsInternal copy];
    }
}

- (NSString *)pluginsRoot {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    NSString *root = [docs stringByAppendingPathComponent:@"DylixPlugins"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}

- (void)recordError:(NSString *)error forPluginName:(NSString *)name {
    if (!name) return;
    @synchronized (self) {
        self.errors[name] = error ?: @"error";
    }
}

- (nullable NSString *)lastErrorForPlugin:(DXDshPlugin *)plugin {
    NSString *err = nil;
    @synchronized (self) {
        err = self.errors[plugin.name];
    }
    return err ?: plugin.loadError;
}

- (DXDshRuntime *)runtimeForPlugin:(DXDshPlugin *)plugin {
    if (!plugin.name) return nil;
    @synchronized (self) {
        DXDshRuntime *rt = self.runtimes[plugin.name];
        if (!rt) {
            rt = [[DXDshRuntime alloc] initWithPlugin:plugin host:self];
            self.runtimes[plugin.name] = rt;
        }
        return rt;
    }
}

- (void)destroyRuntimeForPluginNamed:(NSString *)name {
    if (!name) return;
    DXDshRuntime *rt = nil;
    @synchronized (self) {
        rt = self.runtimes[name];
        if (rt) [self.runtimes removeObjectForKey:name];
    }
    if (rt) {
        dispatch_sync(rt.queue, ^{
            [rt teardown];
        });
    }
}

- (void)reload {
    dispatch_async(self.scanQueue, ^{
        NSString *root = [self pluginsRoot];
        NSArray<DXDshRuntime *> *existing = nil;
        @synchronized (self) {
            existing = [self.runtimes allValues];
            [self.runtimes removeAllObjects];
        }
        for (DXDshRuntime *rt in existing) {
            dispatch_sync(rt.queue, ^{
                [rt teardown];
            });
        }
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *entries = [[fm contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)];
        NSMutableArray<DXDshPlugin *> *found = [NSMutableArray array];
        NSMutableSet<NSString *> *globalIDs = [NSMutableSet set];
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        for (NSString *entry in entries) {
            if ([entry hasPrefix:@"."]) continue;
            NSString *dir = [root stringByAppendingPathComponent:entry];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
            DXDshPlugin *plugin = [[DXDshPlugin alloc] init];
            plugin.directory = dir;
            plugin.name = entry;
            NSData *data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"package.json"]];
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if (![json isKindOfClass:[NSDictionary class]]) {
                plugin.loadError = @"package.json 缺失或解析失败";
                [found addObject:plugin];
                continue;
            }
            plugin.packageJSON = (NSDictionary *)json;
            id nameValue = ((NSDictionary *)json)[@"name"];
            if ([nameValue isKindOfClass:[NSString class]] && [nameValue length]) {
                plugin.name = nameValue;
            } else {
                plugin.loadError = @"package.json 缺少 name";
            }
            id dsh = ((NSDictionary *)json)[@"dshGo"];
            NSDictionary *manifest = [dsh isKindOfClass:[NSDictionary class]] ? (NSDictionary *)dsh : nil;
            plugin.manifest = manifest;
            if (!plugin.loadError) {
                if (!manifest) {
                    plugin.loadError = @"缺少 dshGo 清单";
                } else if (![manifest[@"v"] isKindOfClass:[NSNumber class]] || [manifest[@"v"] integerValue] != 1) {
                    plugin.loadError = @"dshGo 版本不支持";
                }
            }
            if (!plugin.loadError) {
                id contribValue = manifest[@"contributes"];
                NSDictionary *contrib = [contribValue isKindOfClass:[NSDictionary class]] ? (NSDictionary *)contribValue : @{};
                NSMutableSet<NSString *> *ownIDs = [NSMutableSet set];
                NSString *dup = nil;
                for (NSString *surface in contrib) {
                    id items = contrib[surface];
                    if (![items isKindOfClass:[NSArray class]]) continue;
                    for (id item in (NSArray *)items) {
                        if (![item isKindOfClass:[NSDictionary class]]) continue;
                        id iid = ((NSDictionary *)item)[@"id"];
                        if (![iid isKindOfClass:[NSString class]] || ![iid length]) continue;
                        if ([globalIDs containsObject:iid] || [ownIDs containsObject:iid]) { dup = iid; break; }
                        [ownIDs addObject:iid];
                    }
                    if (dup) break;
                }
                if (dup) {
                    plugin.loadError = [NSString stringWithFormat:@"贡献 id 重复: %@", dup];
                } else {
                    [globalIDs unionSet:ownIDs];
                }
            }
            if (!plugin.loadError) {
                NSString *mainRel = ((NSDictionary *)json)[@"main"];
                if (![mainRel isKindOfClass:[NSString class]] || ![mainRel length]) mainRel = @"lib/index.js";
                NSString *mainPath = [dir stringByAppendingPathComponent:mainRel];
                BOOL mainIsDir = NO;
                if (![fm fileExistsAtPath:mainPath isDirectory:&mainIsDir] || mainIsDir) {
                    plugin.loadError = @"入口文件不存在";
                }
            }
            NSNumber *en = [defaults objectForKey:[@"dshplugin.enabled." stringByAppendingString:plugin.name]];
            plugin.enabled = en ? en.boolValue : YES;
            [found addObject:plugin];
        }
        @synchronized (self) {
            self.pluginsInternal = found;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:DXDshPluginsDidChangeNotification object:self];
        });
    });
}

- (nullable DXDshPlugin *)pluginNamed:(NSString *)name {
    if (!name) return nil;
    @synchronized (self) {
        for (DXDshPlugin *p in self.pluginsInternal) {
            if ([p.name isEqualToString:name]) return p;
        }
    }
    return nil;
}

- (void)setEnabled:(BOOL)enabled forPlugin:(DXDshPlugin *)plugin {
    plugin.enabled = enabled;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:enabled forKey:[@"dshplugin.enabled." stringByAppendingString:plugin.name]];
    [defaults synchronize];
    if (!enabled) {
        [self destroyRuntimeForPluginNamed:plugin.name];
    }
}

- (BOOL)removePlugin:(DXDshPlugin *)plugin error:(NSError **)error {
    [self destroyRuntimeForPluginNamed:plugin.name];
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:plugin.directory error:error];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:[@"dshplugin.enabled." stringByAppendingString:plugin.name]];
    NSMutableDictionary *grants = [[defaults dictionaryForKey:@"dshplugin.grants"] mutableCopy] ?: [NSMutableDictionary dictionary];
    [grants removeObjectForKey:plugin.name];
    [defaults setObject:grants forKey:@"dshplugin.grants"];
    [defaults synchronize];
    @synchronized (self) {
        [self.pluginsInternal removeObject:plugin];
        [self.errors removeObjectForKey:plugin.name];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:DXDshPluginsDidChangeNotification object:self];
    });
    return ok;
}

- (BOOL)grantForPlugin:(DXDshPlugin *)plugin want:(NSString *)want {
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"dshplugin.grants"];
    id arr = all[plugin.name];
    return [arr isKindOfClass:[NSArray class]] && [arr containsObject:want];
}

- (void)setGrant:(BOOL)granted forPlugin:(DXDshPlugin *)plugin want:(NSString *)want {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *all = [[defaults dictionaryForKey:@"dshplugin.grants"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *arr = [all[plugin.name] mutableCopy] ?: [NSMutableArray array];
    if (granted) {
        if (![arr containsObject:want]) [arr addObject:want];
    } else {
        [arr removeObject:want];
    }
    all[plugin.name] = arr;
    [defaults setObject:all forKey:@"dshplugin.grants"];
    [defaults synchronize];
}

- (NSArray<DXDshPlugin *> *)enabledPlugins {
    @synchronized (self) {
        NSMutableArray<DXDshPlugin *> *out = [NSMutableArray array];
        for (DXDshPlugin *p in self.pluginsInternal) {
            if (p.enabled && !p.loadError) [out addObject:p];
        }
        return out;
    }
}

- (NSDictionary *)capsForSurface:(NSString *)surface {
    return @{@"protocol": @1,
             @"app": @"1.1.4",
             @"locale": ([NSLocale currentLocale].localeIdentifier ?: @""),
             @"surfaces": @[@"session.tab", @"features", @"chat.panel", @"plugin"],
             @"components": @[@"stack", @"row", @"text", @"metric", @"chart", @"compare", @"steps", @"callout", @"list", @"keyValue", @"progress", @"table", @"actions", @"options", @"confirm", @"image", @"emptyState"],
             @"features": @[]};
}

- (NSMutableDictionary *)scopedScope:(NSDictionary *)scope {
    NSMutableDictionary *s = [scope mutableCopy] ?: [NSMutableDictionary dictionary];
    s[@"locale"] = [NSLocale currentLocale].localeIdentifier ?: @"";
    return s;
}

- (void)invokeOnForPlugin:(DXDshPlugin *)plugin
                 actionID:(NSString *)actionID
                  surface:(NSString *)surface
                    scope:(NSDictionary *)scope
                onPending:(nullable void (^)(NSString *label))onPending
               completion:(void (^)(NSDictionary * _Nullable))completion {
    if (!plugin.enabled || plugin.loadError) {
        DXDshCompleteOnMain(completion, nil);
        return;
    }
    DXDshRuntime *rt = [self runtimeForPlugin:plugin];
    if (!rt) {
        DXDshCompleteOnMain(completion, nil);
        return;
    }
    dispatch_async(rt.queue, ^{
        if (![rt ensureLoaded]) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        JSValue *fn = rt.context[@"__dshRegistry"][@"on"][actionID];
        if (!fn || ![rt isFunction:fn]) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        NSMutableDictionary *s = [self scopedScope:scope];
        NSDictionary *event = @{@"surface": (surface ?: @""),
                                @"id": (actionID ?: @""),
                                @"locale": (s[@"locale"] ?: @"")};
        JSValue *result = [fn callWithArguments:@[s, event]];
        if (rt.context.exception) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        [rt handleValue:result onPending:onPending completion:completion];
    });
}

- (nullable void (^)(void))startStripForPlugin:(DXDshPlugin *)plugin
                                        stripID:(NSString *)stripID
                                          scope:(NSDictionary *)scope
                                           emit:(void (^)(NSDictionary *value))emit {
    if (!plugin.enabled || plugin.loadError) return nil;
    DXDshRuntime *rt = [self runtimeForPlugin:plugin];
    if (!rt) return nil;
    __block JSValue *cancelFn = nil;
    __block BOOL found = NO;
    dispatch_sync(rt.queue, ^{
        if (![rt ensureLoaded]) return;
        JSValue *fn = rt.context[@"__dshRegistry"][@"strip"][stripID];
        if (!fn || ![rt isFunction:fn]) return;
        found = YES;
        NSMutableDictionary *s = [self scopedScope:scope];
        void (^emitBlock)(JSValue *) = ^(JSValue *val) {
            id obj = [val toObject];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = (NSDictionary *)obj;
                dispatch_async(dispatch_get_main_queue(), ^{
                    emit(d);
                });
            }
        };
        JSValue *ret = [fn callWithArguments:@[s, emitBlock, [self capsForSurface:@"composer.strip"]]];
        if (rt.context.exception) { found = NO; return; }
        if (ret && [rt isFunction:ret]) {
            cancelFn = ret;
            [rt.subscriptionCancels addObject:ret];
        }
    });
    if (!found) return nil;
    __weak DXDshRuntime *weakRT = rt;
    JSValue *capturedCancel = cancelFn;
    return ^{
        DXDshRuntime *strongRT = weakRT;
        if (!strongRT || !capturedCancel) return;
        dispatch_async(strongRT.queue, ^{
            [capturedCancel callWithArguments:@[]];
            [strongRT.subscriptionCancels removeObject:capturedCancel];
        });
    };
}

- (nullable NSDictionary *)panelViewForPlugin:(DXDshPlugin *)plugin
                                      panelID:(NSString *)panelID
                                        scope:(NSDictionary *)scope {
    if (!plugin.enabled || plugin.loadError) return nil;
    DXDshRuntime *rt = [self runtimeForPlugin:plugin];
    if (!rt) return nil;
    __block NSDictionary *view = nil;
    dispatch_sync(rt.queue, ^{
        if (![rt ensureLoaded]) return;
        JSValue *def = rt.context[@"__dshRegistry"][@"panel"][panelID];
        if (!def || [def isUndefined] || [def isNull]) return;
        JSValue *viewFn = def[@"view"];
        if (!viewFn || ![rt isFunction:viewFn]) return;
        NSMutableDictionary *s = [self scopedScope:scope];
        JSValue *ret = [viewFn callWithArguments:@[s, [self capsForSurface:@"chat.panel"]]];
        if (rt.context.exception) return;
        id obj = [ret toObject];
        if ([obj isKindOfClass:[NSDictionary class]]) view = (NSDictionary *)obj;
    });
    return view;
}

- (nullable void (^)(void))startPanelDataForPlugin:(DXDshPlugin *)plugin
                                            panelID:(NSString *)panelID
                                              scope:(NSDictionary *)scope
                                               emit:(void (^)(NSDictionary *data))emit {
    if (!plugin.enabled || plugin.loadError) return nil;
    DXDshRuntime *rt = [self runtimeForPlugin:plugin];
    if (!rt) return nil;
    __block JSValue *cancelFn = nil;
    __block BOOL found = NO;
    dispatch_sync(rt.queue, ^{
        if (![rt ensureLoaded]) return;
        JSValue *def = rt.context[@"__dshRegistry"][@"panel"][panelID];
        if (!def || [def isUndefined] || [def isNull]) return;
        JSValue *dataFn = def[@"data"];
        if (!dataFn || ![rt isFunction:dataFn]) return;
        found = YES;
        NSMutableDictionary *s = [self scopedScope:scope];
        void (^emitBlock)(JSValue *) = ^(JSValue *val) {
            id obj = [val toObject];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = (NSDictionary *)obj;
                dispatch_async(dispatch_get_main_queue(), ^{
                    emit(d);
                });
            }
        };
        JSValue *ret = [dataFn callWithArguments:@[s, emitBlock, [self capsForSurface:@"chat.panel"]]];
        if (rt.context.exception) { found = NO; return; }
        if (ret && [rt isFunction:ret]) {
            cancelFn = ret;
            [rt.subscriptionCancels addObject:ret];
        }
    });
    if (!found) return nil;
    __weak DXDshRuntime *weakRT = rt;
    JSValue *capturedCancel = cancelFn;
    return ^{
        DXDshRuntime *strongRT = weakRT;
        if (!strongRT || !capturedCancel) return;
        dispatch_async(strongRT.queue, ^{
            [capturedCancel callWithArguments:@[]];
            [strongRT.subscriptionCancels removeObject:capturedCancel];
        });
    };
}

- (void)invokePanelActionForPlugin:(DXDshPlugin *)plugin
                           panelID:(NSString *)panelID
                            action:(NSString *)action
                             scope:(NSDictionary *)scope
                             event:(NSDictionary *)event
                         onPending:(nullable void (^)(NSString *label))onPending
                        completion:(void (^)(NSDictionary * _Nullable))completion {
    if (!plugin.enabled || plugin.loadError) {
        DXDshCompleteOnMain(completion, nil);
        return;
    }
    DXDshRuntime *rt = [self runtimeForPlugin:plugin];
    if (!rt) {
        DXDshCompleteOnMain(completion, nil);
        return;
    }
    dispatch_async(rt.queue, ^{
        if (![rt ensureLoaded]) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        JSValue *def = rt.context[@"__dshRegistry"][@"panel"][panelID];
        if (!def || [def isUndefined] || [def isNull]) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        JSValue *fn = def[@"actions"][action];
        if (!fn || ![rt isFunction:fn]) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        NSMutableDictionary *s = [self scopedScope:scope];
        JSValue *result = [fn callWithArguments:@[s, (event ?: @{})]];
        if (rt.context.exception) {
            DXDshCompleteOnMain(completion, nil);
            return;
        }
        [rt handleValue:result onPending:onPending completion:completion];
    });
}

@end
