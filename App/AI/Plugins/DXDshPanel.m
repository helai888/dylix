#import "DXDshPlugin.h"
#import "../../DXTheme.h"
#import <objc/runtime.h>

static NSString *DXDshString(id value) {
    if (!value || value == [NSNull null]) return @"—";
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value length] ? (NSString *)value : @"—";
    if ([value isKindOfClass:[NSNumber class]]) {
        NSNumber *n = (NSNumber *)value;
        if (CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID()) return n.boolValue ? @"true" : @"false";
        return n.stringValue;
    }
    return @"—";
}

static NSNumber *DXDshNumber(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return (NSNumber *)value;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![s length]) return nil;
        NSNumberFormatter *f = [NSNumberFormatter new];
        f.numberStyle = NSNumberFormatterDecimalStyle;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        return [f numberFromString:[s stringByReplacingOccurrencesOfString:@"," withString:@""]];
    }
    return nil;
}

static NSString *DXDshLocalized(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)value;
        NSString *lang = [[NSLocale preferredLanguages] firstObject] ?: @"en";
        NSString *key = [lang.lowercaseString hasPrefix:@"zh"] ? @"zh" : @"en";
        id hit = d[key];
        if ([hit isKindOfClass:[NSString class]]) return hit;
        for (NSString *fallback in @[@"zh", @"en"]) {
            id v = d[fallback];
            if ([v isKindOfClass:[NSString class]]) return v;
        }
        for (id v in [d allValues]) if ([v isKindOfClass:[NSString class]]) return v;
    }
    return nil;
}

static id DXDshLookup(NSDictionary *data, NSString *path) {
    if (![path hasPrefix:@"data"]) return [NSNull null];
    NSMutableArray *segments = [NSMutableArray array];
    NSUInteger i = 4, len = path.length;
    while (i < len) {
        unichar c = [path characterAtIndex:i];
        if (c == '.') {
            NSUInteger start = ++i;
            while (i < len && [path characterAtIndex:i] != '.' && [path characterAtIndex:i] != '[') i++;
            if (i == start) return [NSNull null];
            [segments addObject:[path substringWithRange:NSMakeRange(start, i - start)]];
        } else if (c == '[') {
            NSUInteger start = ++i;
            while (i < len && [path characterAtIndex:i] != ']') i++;
            if (i >= len || i == start) return [NSNull null];
            [segments addObject:[path substringWithRange:NSMakeRange(start, i - start)]];
            i++;
        } else {
            return [NSNull null];
        }
    }
    id current = data;
    for (NSString *segment in segments) {
        if ([current isKindOfClass:[NSDictionary class]]) {
            id v = ((NSDictionary *)current)[segment];
            if (!v || v == [NSNull null]) return [NSNull null];
            current = v;
        } else if ([current isKindOfClass:[NSArray class]]) {
            NSInteger idx = segment.integerValue;
            if (![[NSString stringWithFormat:@"%ld", (long)idx] isEqualToString:segment] && ![segment isEqualToString:@"0"]) return [NSNull null];
            NSArray *a = (NSArray *)current;
            if (idx < 0 || idx >= (NSInteger)a.count) return [NSNull null];
            current = a[(NSUInteger)idx];
            if (!current || current == [NSNull null]) return [NSNull null];
        } else {
            return [NSNull null];
        }
    }
    return current ?: [NSNull null];
}

static id DXDshResolve(id value, NSDictionary *data) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)value;
        id path = d[@"$"];
        if ([path isKindOfClass:[NSString class]]) return DXDshLookup(data, (NSString *)path);
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:d.count];
        for (id key in d) out[key] = DXDshResolve(d[key], data);
        return out;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:((NSArray *)value).count];
        for (id item in (NSArray *)value) [out addObject:DXDshResolve(item, data)];
        return out;
    }
    return value ?: [NSNull null];
}

static UIColor *DXDshToneColor(NSString *tone) {
    if ([tone isEqualToString:@"good"]) return [UIColor systemGreenColor];
    if ([tone isEqualToString:@"warn"]) return [UIColor systemOrangeColor];
    if ([tone isEqualToString:@"bad"]) return [UIColor systemRedColor];
    if ([tone isEqualToString:@"info"]) return [UIColor systemBlueColor];
    if ([tone isEqualToString:@"muted"]) return DXSecondaryLabelColor();
    return DXLabelColor();
}

static UILabel *DXDshLabel(NSString *text, UIFont *font, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    return label;
}

static UIImage *DXDshIconImage(NSString *name) {
    static NSDictionary *map = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{@"bolt": @"bolt.fill", @"star": @"star.fill", @"sparkle": @"sparkles", @"heart": @"heart.fill",
                @"flag": @"flag.fill", @"bookmark": @"bookmark.fill", @"pin": @"pin.fill", @"bell": @"bell.fill",
                @"clock": @"clock", @"alarm": @"alarm", @"calendar": @"calendar", @"todo": @"checklist",
                @"note": @"note.text", @"document": @"doc", @"folder": @"folder", @"search": @"magnifyingglass",
                @"code": @"chevron.left.forwardslash.chevron.right", @"terminal": @"terminal", @"globe": @"globe",
                @"chart": @"chart.bar", @"lightbulb": @"lightbulb", @"book": @"book", @"puzzle": @"puzzlepiece",
                @"robot": @"cpu", @"chat": @"text.bubble", @"mail": @"envelope", @"translate": @"character.bubble",
                @"image": @"photo", @"camera": @"camera", @"mic": @"mic", @"link": @"link", @"summary": @"list.bullet.rectangle",
                @"wrench": @"wrench", @"bug": @"ant", @"travel": @"airplane", @"school": @"graduationcap",
                @"home": @"house", @"play": @"play.fill", @"refresh": @"arrow.clockwise", @"archive": @"archivebox",
                @"team": @"person.3", @"wallet": @"wallet.pass", @"palette": @"paintpalette", @"coin": @"dollarsign.circle",
                @"money": @"banknote", @"speaker": @"speaker.wave.2", @"read": @"eyeglasses", @"copy": @"doc.on.doc",
                @"quote": @"quote.bubble", @"share": @"square.and.arrow.up", @"edit": @"pencil", @"write": @"square.and.pencil",
                @"save": @"square.and.arrow.down", @"paste": @"doc.on.clipboard", @"add": @"plus", @"remove": @"minus",
                @"delete": @"trash", @"clear": @"xmark.circle", @"check": @"checkmark", @"done": @"checkmark.circle",
                @"success": @"checkmark.circle", @"error": @"xmark.octagon", @"warning": @"exclamationmark.triangle",
                @"info": @"info.circle", @"question": @"questionmark.circle", @"pending": @"hourglass",
                @"running": @"play.circle", @"tip": @"lightbulb", @"list": @"list.bullet", @"table": @"tablecells",
                @"panel": @"rectangle.3.group", @"menu": @"line.3.horizontal", @"more": @"ellipsis",
                @"expand": @"arrow.up.left.and.arrow.down.right", @"collapse": @"arrow.down.right.and.arrow.up.left",
                @"file": @"doc", @"settings": @"gearshape", @"user": @"person", @"account": @"person.crop.circle",
                @"send": @"paperplane", @"download": @"arrow.down.circle", @"downloads": @"arrow.down.circle",
                @"external": @"arrow.up.forward.app", @"time": @"clock", @"today": @"calendar", @"schedule": @"calendar.badge.clock",
                @"cloud": @"cloud", @"server": @"server.rack", @"power": @"power", @"theme": @"paintbrush",
                @"plugin": @"puzzlepiece", @"bot": @"cpu", @"model": @"cube", @"tool": @"wrench.and.screwdriver",
                @"goal": @"target", @"plan": @"list.clipboard", @"job": @"briefcase", @"command": @"command",
                @"web": @"globe", @"history": @"clock.arrow.circlepath", @"phone": @"iphone", @"computer": @"desktopcomputer"};
    });
    NSString *symbol = map[name] ?: @"circle";
    return [UIImage systemImageNamed:symbol];
}

static const void *kDXDshActionKey = &kDXDshActionKey;

@interface DXDshPanelVC : UIViewController
@property (nonatomic, strong) DXDshPlugin *plugin;
@property (nonatomic, copy) NSDictionary *panelItem;
@property (nonatomic, copy) NSDictionary *scope;
@property (nonatomic, copy, nullable) void (^onEffects)(NSDictionary *effects);
@property (nonatomic, copy) NSString *panelID;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *stackView;
@property (nonatomic, strong) NSDictionary *viewTree;
@property (nonatomic, strong) NSMutableDictionary *data;
@property (nonatomic, copy, nullable) void (^cancelData)(void);
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) NSMutableDictionary *optionOverrides;
@property (nonatomic, weak) UILabel *toastLabel;
@end

@implementation DXDshPanelVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = DXBackgroundColor();
    self.data = [NSMutableDictionary dictionary];
    self.optionOverrides = [NSMutableDictionary dictionary];
    self.scrollView = [UIScrollView new];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];
    self.stackView = [UIStackView new];
    self.stackView.axis = UILayoutConstraintAxisVertical;
    self.stackView.spacing = 12;
    self.stackView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:self.stackView];
    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.stackView.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:16],
        [self.stackView.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor constant:16],
        [self.stackView.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor constant:-16],
        [self.stackView.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:-16],
        [self.stackView.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    [self reloadViewTree];
    [self startData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.cancelData) {
        self.cancelData();
        self.cancelData = nil;
    }
    [self.spinner stopAnimating];
}

- (void)reloadViewTree {
    self.viewTree = [[DXDshPluginHost sharedHost] panelViewForPlugin:self.plugin panelID:self.panelID scope:self.scope ?: @{}];
    [self render];
}

- (void)startData {
    if (self.cancelData) {
        self.cancelData();
        self.cancelData = nil;
    }
    __weak typeof(self) weak = self;
    self.cancelData = [[DXDshPluginHost sharedHost] startPanelDataForPlugin:self.plugin panelID:self.panelID scope:self.scope ?: @{} emit:^(NSDictionary *data) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DXDshPanelVC *strong = weak;
            if (!strong || ![data isKindOfClass:[NSDictionary class]]) return;
            strong.data = [data mutableCopy];
            [strong render];
        });
    }];
}

- (void)render {
    for (UIView *sub in [self.stackView.arrangedSubviews copy]) {
        [self.stackView removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }
    if (![self.viewTree isKindOfClass:[NSDictionary class]]) {
        NSString *error = [[DXDshPluginHost sharedHost] lastErrorForPlugin:self.plugin];
        UILabel *label = DXDshLabel(error.length ? error : @"插件未提供面板", [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
        label.textAlignment = NSTextAlignmentCenter;
        [self.stackView addArrangedSubview:label];
        return;
    }
    NSDictionary *resolved = DXDshResolve(self.viewTree, self.data);
    if (![resolved isKindOfClass:[NSDictionary class]]) return;
    NSString *type = [resolved[@"type"] isKindOfClass:[NSString class]] ? resolved[@"type"] : @"stack";
    if ([type isEqualToString:@"stack"]) {
        NSArray *children = [resolved[@"children"] isKindOfClass:[NSArray class]] ? resolved[@"children"] : @[];
        for (id child in children) {
            if (![child isKindOfClass:[NSDictionary class]]) continue;
            UIView *view = [self viewForComponent:(NSDictionary *)child];
            if (view) [self.stackView addArrangedSubview:[self wrappedIfNeeded:view forType:((NSDictionary *)child)[@"type"]]];
        }
        if (!self.stackView.arrangedSubviews.count) {
            UILabel *label = DXDshLabel(@"暂无数据", [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
            label.textAlignment = NSTextAlignmentCenter;
            [self.stackView addArrangedSubview:label];
        }
    } else {
        UIView *view = [self viewForComponent:resolved];
        if (view) [self.stackView addArrangedSubview:[self wrappedIfNeeded:view forType:type]];
    }
}

- (UIView *)wrappedIfNeeded:(UIView *)view forType:(NSString *)type {
    if ([type isEqualToString:@"actions"] || [type isEqualToString:@"options"] || [type isEqualToString:@"confirm"]) return view;
    UIView *card = [UIView new];
    DXApplyCardStyle(card, 16);
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [view.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [view.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
        [view.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14]
    ]];
    return card;
}

- (UIStackView *)stackWithAxis:(UILayoutConstraintAxis)axis spacing:(CGFloat)spacing {
    UIStackView *stack = [UIStackView new];
    stack.axis = axis;
    stack.spacing = spacing;
    return stack;
}

- (UIView *)viewForComponent:(NSDictionary *)node {
    NSString *type = [node[@"type"] isKindOfClass:[NSString class]] ? node[@"type"] : nil;
    if (!type) return nil;
    if ([type isEqualToString:@"stack"]) return [self stackViewForNode:node horizontal:NO];
    if ([type isEqualToString:@"row"]) return [self stackViewForNode:node horizontal:YES];
    if ([type isEqualToString:@"text"]) return [self textViewForNode:node];
    if ([type isEqualToString:@"metric"]) return [self metricViewForNode:node];
    if ([type isEqualToString:@"chart"]) return [self chartViewForNode:node];
    if ([type isEqualToString:@"compare"]) return [self compareViewForNode:node];
    if ([type isEqualToString:@"steps"]) return [self stepsViewForNode:node];
    if ([type isEqualToString:@"callout"]) return [self calloutViewForNode:node];
    if ([type isEqualToString:@"list"]) return [self listViewForNode:node];
    if ([type isEqualToString:@"keyValue"]) return [self keyValueViewForNode:node];
    if ([type isEqualToString:@"progress"]) return [self progressViewForNode:node];
    if ([type isEqualToString:@"table"]) return [self tableViewForNode:node];
    if ([type isEqualToString:@"actions"]) return [self actionsViewForNode:node];
    if ([type isEqualToString:@"options"]) return [self optionsViewForNode:node];
    if ([type isEqualToString:@"confirm"]) return [self confirmViewForNode:node];
    if ([type isEqualToString:@"image"]) return [self imageViewForNode:node];
    if ([type isEqualToString:@"emptyState"]) return [self emptyStateViewForNode:node];
    return nil;
}

- (UIView *)stackViewForNode:(NSDictionary *)node horizontal:(BOOL)horizontal {
    UIStackView *stack = [self stackWithAxis:horizontal ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical spacing:10];
    if (horizontal) {
        stack.distribution = UIStackViewDistributionFillEqually;
        stack.alignment = UIStackViewAlignmentTop;
    }
    NSArray *children = [node[@"children"] isKindOfClass:[NSArray class]] ? node[@"children"] : @[];
    for (id child in children) {
        if (![child isKindOfClass:[NSDictionary class]]) continue;
        UIView *view = [self viewForComponent:(NSDictionary *)child];
        if (view) [stack addArrangedSubview:view];
    }
    return stack;
}

- (UIView *)textViewForNode:(NSDictionary *)node {
    NSString *tone = [node[@"tone"] isKindOfClass:[NSString class]] ? node[@"tone"] : nil;
    UIColor *color = [tone isEqualToString:@"muted"] ? DXSecondaryLabelColor() : DXLabelColor();
    return DXDshLabel(DXDshString(node[@"text"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], color);
}

- (UIView *)metricViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:4];
    [stack addArrangedSubview:DXDshLabel(DXDshString(node[@"label"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
    NSString *tone = [node[@"tone"] isKindOfClass:[NSString class]] ? node[@"tone"] : nil;
    UIColor *valueColor = tone ? DXDshToneColor(tone) : DXLabelColor();
    UILabel *value = DXDshLabel(DXDshString(node[@"value"]), [UIFont systemFontOfSize:28 weight:UIFontWeightSemibold], valueColor);
    value.numberOfLines = 1;
    value.adjustsFontSizeToFitWidth = YES;
    value.minimumScaleFactor = 0.6;
    [stack addArrangedSubview:value];
    if (node[@"caption"] && node[@"caption"] != [NSNull null]) {
        [stack addArrangedSubview:DXDshLabel(DXDshString(node[@"caption"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
    }
    return stack;
}

- (UIView *)chartViewForNode:(NSDictionary *)node {
    NSString *kind = [node[@"kind"] isKindOfClass:[NSString class]] ? node[@"kind"] : @"bar";
    if (![kind isEqualToString:@"bar"]) {
        return DXDshLabel(node[@"caption"] ? DXDshString(node[@"caption"]) : @"暂不支持此图表类型", [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
    }
    NSArray *categories = [node[@"categories"] isKindOfClass:[NSArray class]] ? node[@"categories"] : @[];
    NSArray *series = [node[@"series"] isKindOfClass:[NSArray class]] ? node[@"series"] : @[];
    NSArray *values = @[];
    if (series.count && [series[0] isKindOfClass:[NSDictionary class]]) {
        id v = ((NSDictionary *)series[0])[@"values"];
        if ([v isKindOfClass:[NSArray class]]) values = v;
    }
    double max = 0;
    for (id v in values) {
        NSNumber *n = DXDshNumber(v);
        if (n && n.doubleValue > max) max = n.doubleValue;
    }
    UIStackView *outer = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:8];
    if (node[@"unit"] && node[@"unit"] != [NSNull null]) {
        [outer addArrangedSubview:DXDshLabel(DXDshString(node[@"unit"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
    }
    UIStackView *bars = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:6];
    bars.distribution = UIStackViewDistributionFillEqually;
    bars.alignment = UIStackViewAlignmentBottom;
    NSUInteger count = MAX(categories.count, values.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSNumber *n = i < values.count ? DXDshNumber(values[i]) : nil;
        double fraction = (n && max > 0) ? n.doubleValue / max : 0;
        UIStackView *column = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:4];
        column.alignment = UIStackViewAlignmentFill;
        UILabel *valueLabel = DXDshLabel(n ? DXDshString(n) : @"—", [UIFont preferredFontForTextStyle:UIFontTextStyleCaption2], DXSecondaryLabelColor());
        valueLabel.textAlignment = NSTextAlignmentCenter;
        [column addArrangedSubview:valueLabel];
        UIView *track = [UIView new];
        track.backgroundColor = UIColor.clearColor;
        [track.heightAnchor constraintEqualToConstant:110].active = YES;
        UIView *bar = [UIView new];
        bar.backgroundColor = DXBrandColor();
        bar.layer.cornerRadius = 4;
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        [track addSubview:bar];
        CGFloat height = MAX(2.0, fraction * 110.0);
        [NSLayoutConstraint activateConstraints:@[
            [bar.leadingAnchor constraintEqualToAnchor:track.leadingAnchor constant:4],
            [bar.trailingAnchor constraintEqualToAnchor:track.trailingAnchor constant:-4],
            [bar.bottomAnchor constraintEqualToAnchor:track.bottomAnchor],
            [bar.heightAnchor constraintEqualToConstant:height]
        ]];
        [column addArrangedSubview:track];
        UILabel *catLabel = DXDshLabel(i < categories.count ? DXDshString(categories[i]) : @"", [UIFont preferredFontForTextStyle:UIFontTextStyleCaption2], DXSecondaryLabelColor());
        catLabel.textAlignment = NSTextAlignmentCenter;
        catLabel.numberOfLines = 1;
        [column addArrangedSubview:catLabel];
        [bars addArrangedSubview:column];
    }
    [outer addArrangedSubview:bars];
    if (node[@"caption"] && node[@"caption"] != [NSNull null]) {
        [outer addArrangedSubview:DXDshLabel(DXDshString(node[@"caption"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
    }
    return outer;
}

- (UIView *)compareViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
    stack.distribution = UIStackViewDistributionFillEqually;
    stack.alignment = UIStackViewAlignmentTop;
    NSArray *items = [node[@"items"] isKindOfClass:[NSArray class]] ? node[@"items"] : @[];
    for (id raw in items) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *item = (NSDictionary *)raw;
        UIView *box = [UIView new];
        box.backgroundColor = DXSurfaceMutedColor();
        box.layer.cornerRadius = 12;
        UIStackView *inner = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:6];
        inner.translatesAutoresizingMaskIntoConstraints = NO;
        [box addSubview:inner];
        [NSLayoutConstraint activateConstraints:@[
            [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:10],
            [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:10],
            [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-10],
            [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-10]
        ]];
        [inner addArrangedSubview:DXDshLabel(DXDshString(item[@"title"]), [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline], DXLabelColor())];
        if (item[@"badge"] && item[@"badge"] != [NSNull null]) {
            [inner addArrangedSubview:DXDshLabel(DXDshString(item[@"badge"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXBrandColor())];
        }
        id rows = item[@"rows"];
        if ([rows isKindOfClass:[NSArray class]]) {
            for (id row in (NSArray *)rows) {
                if (![row isKindOfClass:[NSArray class]] || !((NSArray *)row).count) continue;
                NSArray *pair = (NSArray *)row;
                UIStackView *line = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:8];
                [line addArrangedSubview:DXDshLabel(DXDshString(pair[0]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
                UILabel *value = DXDshLabel(pair.count > 1 ? DXDshString(pair[1]) : @"—", [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXLabelColor());
                value.textAlignment = NSTextAlignmentRight;
                [line addArrangedSubview:value];
                [inner addArrangedSubview:line];
            }
        } else if ([rows isKindOfClass:[NSDictionary class]]) {
            for (NSString *key in [[rows allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
                UIStackView *line = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:8];
                [line addArrangedSubview:DXDshLabel(key, [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
                UILabel *value = DXDshLabel(DXDshString(rows[key]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXLabelColor());
                value.textAlignment = NSTextAlignmentRight;
                [line addArrangedSubview:value];
                [inner addArrangedSubview:line];
            }
        }
        [stack addArrangedSubview:box];
    }
    return stack;
}

- (UIView *)stepsViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:10];
    NSArray *items = [node[@"items"] isKindOfClass:[NSArray class]] ? node[@"items"] : @[];
    for (id raw in items) {
        NSString *labelText = nil, *status = @"todo", *detail = nil;
        if ([raw isKindOfClass:[NSString class]]) {
            labelText = (NSString *)raw;
        } else if ([raw isKindOfClass:[NSDictionary class]]) {
            NSDictionary *item = (NSDictionary *)raw;
            labelText = DXDshString(item[@"label"]);
            if ([item[@"status"] isKindOfClass:[NSString class]]) status = item[@"status"];
            if (item[@"detail"] && item[@"detail"] != [NSNull null]) detail = DXDshString(item[@"detail"]);
        } else {
            continue;
        }
        UIStackView *rowStack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
        rowStack.alignment = UIStackViewAlignmentTop;
        UIView *dotHost = [UIView new];
        [dotHost.widthAnchor constraintEqualToConstant:12].active = YES;
        [dotHost.heightAnchor constraintEqualToConstant:20].active = YES;
        UIView *dot = [UIView new];
        dot.layer.cornerRadius = 5;
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        if ([status isEqualToString:@"done"]) dot.backgroundColor = [UIColor systemGreenColor];
        else if ([status isEqualToString:@"current"]) dot.backgroundColor = DXBrandColor();
        else if ([status isEqualToString:@"failed"]) dot.backgroundColor = [UIColor systemRedColor];
        else dot.backgroundColor = DXSeparatorColor();
        [dotHost addSubview:dot];
        [NSLayoutConstraint activateConstraints:@[
            [dot.widthAnchor constraintEqualToConstant:10],
            [dot.heightAnchor constraintEqualToConstant:10],
            [dot.centerXAnchor constraintEqualToAnchor:dotHost.centerXAnchor],
            [dot.topAnchor constraintEqualToAnchor:dotHost.topAnchor constant:4]
        ]];
        [rowStack addArrangedSubview:dotHost];
        UIStackView *texts = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:2];
        UILabel *label = DXDshLabel(labelText, [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXLabelColor());
        if ([status isEqualToString:@"current"]) label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        if ([status isEqualToString:@"todo"]) label.textColor = DXSecondaryLabelColor();
        [texts addArrangedSubview:label];
        if (detail) [texts addArrangedSubview:DXDshLabel(detail, [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
        [rowStack addArrangedSubview:texts];
        [stack addArrangedSubview:rowStack];
    }
    return stack;
}

- (UIView *)calloutViewForNode:(NSDictionary *)node {
    NSString *tone = [node[@"tone"] isKindOfClass:[NSString class]] ? node[@"tone"] : @"info";
    UIView *box = [UIView new];
    box.backgroundColor = [DXDshToneColor(tone) colorWithAlphaComponent:0.12];
    box.layer.cornerRadius = 12;
    UILabel *label = DXDshLabel(DXDshString(node[@"text"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXLabelColor());
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:box.topAnchor constant:12],
        [label.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],
        [label.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12],
        [label.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-12]
    ]];
    return box;
}

- (NSDictionary *)actionSpecFromValue:(id)action {
    if ([action isKindOfClass:[NSString class]]) return @{@"id": (NSString *)action};
    if ([action isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)action;
        if ([d[@"id"] isKindOfClass:[NSString class]]) {
            NSMutableDictionary *spec = [@{@"id": d[@"id"]} mutableCopy];
            if ([d[@"args"] isKindOfClass:[NSDictionary class]]) spec[@"args"] = d[@"args"];
            return spec;
        }
    }
    return nil;
}

- (UIView *)listViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:0];
    NSArray *items = [node[@"items"] isKindOfClass:[NSArray class]] ? node[@"items"] : @[];
    NSUInteger index = 0;
    for (id raw in items) {
        if (![raw isKindOfClass:[NSDictionary class]]) { index++; continue; }
        NSDictionary *item = (NSDictionary *)raw;
        NSDictionary *spec = [self actionSpecFromValue:item[@"action"]];
        UIView *rowHost = spec ? [UIControl new] : [UIView new];
        UIStackView *rowStack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
        rowStack.alignment = UIStackViewAlignmentCenter;
        rowStack.translatesAutoresizingMaskIntoConstraints = NO;
        [rowHost addSubview:rowStack];
        [NSLayoutConstraint activateConstraints:@[
            [rowStack.topAnchor constraintEqualToAnchor:rowHost.topAnchor constant:10],
            [rowStack.leadingAnchor constraintEqualToAnchor:rowHost.leadingAnchor],
            [rowStack.trailingAnchor constraintEqualToAnchor:rowHost.trailingAnchor],
            [rowStack.bottomAnchor constraintEqualToAnchor:rowHost.bottomAnchor constant:-10]
        ]];
        if ([item[@"icon"] isKindOfClass:[NSString class]]) {
            UIImageView *icon = [[UIImageView alloc] initWithImage:DXDshIconImage(item[@"icon"])];
            icon.contentMode = UIViewContentModeScaleAspectFit;
            icon.tintColor = [item[@"tone"] isKindOfClass:[NSString class]] ? DXDshToneColor(item[@"tone"]) : DXBrandColor();
            [icon.widthAnchor constraintEqualToConstant:20].active = YES;
            [icon.heightAnchor constraintEqualToConstant:20].active = YES;
            [rowStack addArrangedSubview:icon];
        }
        UIStackView *texts = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:2];
        [texts addArrangedSubview:DXDshLabel(DXDshString(item[@"title"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXLabelColor())];
        if (item[@"subtitle"] && item[@"subtitle"] != [NSNull null]) {
            [texts addArrangedSubview:DXDshLabel(DXDshString(item[@"subtitle"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
        }
        [rowStack addArrangedSubview:texts];
        if (item[@"trailing"] && item[@"trailing"] != [NSNull null]) {
            NSString *tone = [item[@"tone"] isKindOfClass:[NSString class]] ? item[@"tone"] : nil;
            UILabel *trailing = DXDshLabel(DXDshString(item[@"trailing"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], tone ? DXDshToneColor(tone) : DXSecondaryLabelColor());
            trailing.textAlignment = NSTextAlignmentRight;
            trailing.numberOfLines = 1;
            [rowStack addArrangedSubview:trailing];
        }
        if (spec) {
            UILabel *chevron = DXDshLabel(@"›", [UIFont systemFontOfSize:20], DXSecondaryLabelColor());
            [rowStack addArrangedSubview:chevron];
            objc_setAssociatedObject(rowHost, kDXDshActionKey, spec, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [(UIControl *)rowHost addTarget:self action:@selector(actionControlTapped:) forControlEvents:UIControlEventTouchUpInside];
        }
        [stack addArrangedSubview:rowHost];
        if (index + 1 < items.count) {
            UIView *line = [UIView new];
            line.backgroundColor = DXSeparatorColor();
            [line.heightAnchor constraintEqualToConstant:1].active = YES;
            [stack addArrangedSubview:line];
        }
        index++;
    }
    return stack;
}

- (UIView *)keyValueViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:8];
    NSMutableArray *pairs = [NSMutableArray array];
    id items = node[@"items"];
    if ([items isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in [[items allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            [pairs addObject:@{@"label": key, @"value": items[key]}];
        }
    } else if ([items isKindOfClass:[NSArray class]]) {
        for (id raw in (NSArray *)items) {
            if ([raw isKindOfClass:[NSArray class]] && ((NSArray *)raw).count) {
                NSArray *pair = (NSArray *)raw;
                NSMutableDictionary *entry = [@{@"label": DXDshString(pair[0]), @"value": pair.count > 1 ? pair[1] : [NSNull null]} mutableCopy];
                [pairs addObject:entry];
            } else if ([raw isKindOfClass:[NSDictionary class]]) {
                [pairs addObject:(NSDictionary *)raw];
            }
        }
    }
    for (NSDictionary *entry in pairs) {
        UIStackView *line = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
        UILabel *name = DXDshLabel(DXDshString(entry[@"label"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
        [line addArrangedSubview:name];
        NSString *tone = [entry[@"tone"] isKindOfClass:[NSString class]] ? entry[@"tone"] : nil;
        UILabel *value = DXDshLabel(DXDshString(entry[@"value"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], tone ? DXDshToneColor(tone) : DXLabelColor());
        value.textAlignment = NSTextAlignmentRight;
        [line addArrangedSubview:value];
        [stack addArrangedSubview:line];
    }
    return stack;
}

- (UIView *)progressViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:6];
    NSNumber *value = DXDshNumber(node[@"value"]);
    NSNumber *max = DXDshNumber(node[@"max"]);
    double maxValue = max ? max.doubleValue : 100.0;
    if (maxValue <= 0) maxValue = 100.0;
    double fraction = value ? value.doubleValue / maxValue : 0;
    fraction = MIN(1.0, MAX(0.0, fraction));
    if (node[@"label"] && node[@"label"] != [NSNull null]) {
        UIStackView *line = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
        [line addArrangedSubview:DXDshLabel(DXDshString(node[@"label"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXLabelColor())];
        UILabel *figure = DXDshLabel(value ? DXDshString(value) : @"—", [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
        figure.textAlignment = NSTextAlignmentRight;
        [line addArrangedSubview:figure];
        [stack addArrangedSubview:line];
    }
    UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    NSString *tone = [node[@"tone"] isKindOfClass:[NSString class]] ? node[@"tone"] : nil;
    bar.progressTintColor = tone ? DXDshToneColor(tone) : DXBrandColor();
    bar.trackTintColor = DXSurfaceMutedColor();
    bar.progress = (float)fraction;
    [stack addArrangedSubview:bar];
    if (node[@"caption"] && node[@"caption"] != [NSNull null]) {
        [stack addArrangedSubview:DXDshLabel(DXDshString(node[@"caption"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
    }
    return stack;
}

- (UIView *)tableViewForNode:(NSDictionary *)node {
    NSArray *columns = [node[@"columns"] isKindOfClass:[NSArray class]] ? node[@"columns"] : @[];
    NSArray *rows = [node[@"rows"] isKindOfClass:[NSArray class]] ? node[@"rows"] : @[];
    UIStackView *grid = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:0];
    CGFloat cellWidth = 110;
    NSMutableArray *headerCells = [NSMutableArray array];
    for (id column in columns) {
        NSString *text = nil;
        if ([column isKindOfClass:[NSDictionary class]]) text = DXDshString(((NSDictionary *)column)[@"label"]);
        else text = DXDshString(column);
        UILabel *label = DXDshLabel(text, [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold], DXLabelColor());
        label.numberOfLines = 1;
        [label.widthAnchor constraintEqualToConstant:cellWidth].active = YES;
        [headerCells addObject:label];
    }
    UIStackView *header = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:8];
    header.backgroundColor = DXSurfaceMutedColor();
    for (UILabel *label in headerCells) [header addArrangedSubview:label];
    [grid addArrangedSubview:header];
    for (id rawRow in rows) {
        if (![rawRow isKindOfClass:[NSArray class]]) continue;
        NSArray *row = (NSArray *)rawRow;
        UIStackView *line = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:8];
        for (NSUInteger i = 0; i < columns.count; i++) {
            UILabel *label = DXDshLabel(i < row.count ? DXDshString(row[i]) : @"—", [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote], DXLabelColor());
            label.numberOfLines = 1;
            label.lineBreakMode = NSLineBreakByTruncatingTail;
            [label.widthAnchor constraintEqualToConstant:cellWidth].active = YES;
            [line addArrangedSubview:label];
        }
        UIView *rowHost = [UIView new];
        line.translatesAutoresizingMaskIntoConstraints = NO;
        [rowHost addSubview:line];
        [NSLayoutConstraint activateConstraints:@[
            [line.topAnchor constraintEqualToAnchor:rowHost.topAnchor constant:7],
            [line.leadingAnchor constraintEqualToAnchor:rowHost.leadingAnchor],
            [line.trailingAnchor constraintLessThanOrEqualToAnchor:rowHost.trailingAnchor],
            [line.bottomAnchor constraintEqualToAnchor:rowHost.bottomAnchor constant:-7]
        ]];
        [grid addArrangedSubview:rowHost];
        UIView *separator = [UIView new];
        separator.backgroundColor = DXSeparatorColor();
        [separator.heightAnchor constraintEqualToConstant:1].active = YES;
        [grid addArrangedSubview:separator];
    }
    [grid.widthAnchor constraintEqualToConstant:MAX(1, columns.count * (cellWidth + 8))].active = YES;
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = YES;
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:grid];
    [NSLayoutConstraint activateConstraints:@[
        [grid.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [grid.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [grid.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [grid.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [grid.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor]
    ]];
    return scroll;
}

- (UIButton *)panelButtonWithTitle:(NSString *)title primary:(BOOL)primary {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    button.layer.cornerRadius = 12;
    if (primary) {
        button.backgroundColor = DXBrandColor();
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    } else {
        button.backgroundColor = DXSurfaceMutedColor();
        [button setTitleColor:DXLabelColor() forState:UIControlStateNormal];
    }
    [button.heightAnchor constraintEqualToConstant:44].active = YES;
    return button;
}

- (UIView *)actionsViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
    stack.distribution = UIStackViewDistributionFillEqually;
    NSArray *items = [node[@"items"] isKindOfClass:[NSArray class]] ? node[@"items"] : @[];
    NSUInteger count = 0;
    for (id raw in items) {
        if (count >= 4) break;
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *item = (NSDictionary *)raw;
        NSDictionary *spec = [self actionSpecFromValue:item[@"action"]];
        if (!spec) continue;
        BOOL primary = [item[@"style"] isEqualToString:@"primary"];
        UIButton *button = [self panelButtonWithTitle:DXDshString(item[@"label"]) primary:primary];
        if ([item[@"icon"] isKindOfClass:[NSString class]]) {
            [button setImage:DXDshIconImage(item[@"icon"]) forState:UIControlStateNormal];
            button.tintColor = primary ? UIColor.whiteColor : DXBrandColor();
            button.imageEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 6);
        }
        objc_setAssociatedObject(button, kDXDshActionKey, spec, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:self action:@selector(actionControlTapped:) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:button];
        count++;
    }
    return stack;
}

- (UIView *)optionsViewForNode:(NSDictionary *)node {
    NSString *optionID = [node[@"id"] isKindOfClass:[NSString class]] ? node[@"id"] : @"";
    BOOL multi = [node[@"multi"] isKindOfClass:[NSNumber class]] ? ((NSNumber *)node[@"multi"]).boolValue : NO;
    NSMutableArray *selected = [NSMutableArray array];
    id override = self.optionOverrides[optionID];
    id source = override ?: node[@"selected"];
    if ([source isKindOfClass:[NSString class]]) [selected addObject:(NSString *)source];
    else if ([source isKindOfClass:[NSArray class]]) for (id v in (NSArray *)source) if ([v isKindOfClass:[NSString class]]) [selected addObject:(NSString *)v];
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:0];
    stack.backgroundColor = DXSurfaceColor();
    stack.layer.cornerRadius = 16;
    NSArray *options = [node[@"options"] isKindOfClass:[NSArray class]] ? node[@"options"] : @[];
    NSUInteger index = 0;
    for (id raw in options) {
        NSString *labelText = nil, *value = nil, *desc = nil;
        if ([raw isKindOfClass:[NSString class]]) {
            labelText = (NSString *)raw;
            value = (NSString *)raw;
        } else if ([raw isKindOfClass:[NSDictionary class]]) {
            NSDictionary *option = (NSDictionary *)raw;
            labelText = DXDshString(option[@"label"]);
            value = [option[@"value"] isKindOfClass:[NSString class]] ? option[@"value"] : labelText;
            if (option[@"description"] && option[@"description"] != [NSNull null]) desc = DXDshString(option[@"description"]);
        } else {
            index++;
            continue;
        }
        BOOL isSelected = [selected containsObject:value];
        UIControl *row = [UIControl new];
        UIStackView *rowStack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
        rowStack.alignment = UIStackViewAlignmentCenter;
        rowStack.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:rowStack];
        [NSLayoutConstraint activateConstraints:@[
            [rowStack.topAnchor constraintEqualToAnchor:row.topAnchor constant:12],
            [rowStack.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14],
            [rowStack.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14],
            [rowStack.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-12]
        ]];
        UIStackView *texts = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:2];
        [texts addArrangedSubview:DXDshLabel(labelText, [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXLabelColor())];
        if (desc) [texts addArrangedSubview:DXDshLabel(desc, [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
        [rowStack addArrangedSubview:texts];
        UILabel *check = DXDshLabel(isSelected ? @"✓" : @"", [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold], DXBrandColor());
        check.textAlignment = NSTextAlignmentRight;
        [check.widthAnchor constraintEqualToConstant:24].active = YES;
        [rowStack addArrangedSubview:check];
        NSDictionary *spec = @{@"id": optionID, @"optionValue": value, @"multi": @(multi), @"selected": [selected copy]};
        objc_setAssociatedObject(row, kDXDshActionKey, spec, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addTarget:self action:@selector(optionRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:row];
        if (index + 1 < options.count) {
            UIView *line = [UIView new];
            line.backgroundColor = DXSeparatorColor();
            [line.heightAnchor constraintEqualToConstant:1].active = YES;
            [stack addArrangedSubview:line];
        }
        index++;
    }
    return stack;
}

- (UIView *)confirmViewForNode:(NSDictionary *)node {
    NSString *confirmID = [node[@"id"] isKindOfClass:[NSString class]] ? node[@"id"] : @"";
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisHorizontal spacing:10];
    stack.distribution = UIStackViewDistributionFillEqually;
    NSString *cancelText = [node[@"cancelLabel"] isKindOfClass:[NSString class]] ? node[@"cancelLabel"] : @"取消";
    NSString *confirmText = [node[@"confirmLabel"] isKindOfClass:[NSString class]] ? node[@"confirmLabel"] : @"确定";
    UIButton *cancel = [self panelButtonWithTitle:cancelText primary:NO];
    objc_setAssociatedObject(cancel, kDXDshActionKey, @{@"id": confirmID, @"confirmed": @NO}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [cancel addTarget:self action:@selector(confirmButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    UIButton *confirm = [self panelButtonWithTitle:confirmText primary:YES];
    objc_setAssociatedObject(confirm, kDXDshActionKey, @{@"id": confirmID, @"confirmed": @YES}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [confirm addTarget:self action:@selector(confirmButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:cancel];
    [stack addArrangedSubview:confirm];
    return stack;
}

- (UIView *)imageViewForNode:(NSDictionary *)node {
    UIView *box = [UIView new];
    box.backgroundColor = DXCodeFillColor();
    box.layer.cornerRadius = 12;
    box.clipsToBounds = YES;
    [box.heightAnchor constraintEqualToConstant:180].active = YES;
    NSString *alt = node[@"alt"] ? DXDshString(node[@"alt"]) : @"图片";
    UILabel *placeholder = DXDshLabel(alt, [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
    placeholder.textAlignment = NSTextAlignmentCenter;
    placeholder.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:placeholder];
    [NSLayoutConstraint activateConstraints:@[
        [placeholder.centerXAnchor constraintEqualToAnchor:box.centerXAnchor],
        [placeholder.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],
        [placeholder.leadingAnchor constraintGreaterThanOrEqualToAnchor:box.leadingAnchor constant:12],
        [placeholder.trailingAnchor constraintLessThanOrEqualToAnchor:box.trailingAnchor constant:-12]
    ]];
    NSString *src = [node[@"src"] isKindOfClass:[NSString class]] ? node[@"src"] : nil;
    if ([src hasPrefix:@"data:image/"]) {
        NSRange comma = [src rangeOfString:@","];
        if (comma.location != NSNotFound) {
            NSData *raw = [[NSData alloc] initWithBase64EncodedString:[src substringFromIndex:comma.location + 1] options:NSDataBase64DecodingIgnoreUnknownCharacters];
            UIImage *image = raw ? [UIImage imageWithData:raw] : nil;
            if (image) [self fillBox:box withImage:image placeholder:placeholder];
        }
    } else if ([src hasPrefix:@"http://"] || [src hasPrefix:@"https://"]) {
        NSURL *url = [NSURL URLWithString:src];
        if (url) {
            __weak UIView *weakBox = box;
            __weak UILabel *weakPlaceholder = placeholder;
            [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *raw, NSURLResponse *response, NSError *error) {
                UIImage *image = raw ? [UIImage imageWithData:raw] : nil;
                if (!image) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (weakBox && weakPlaceholder) [self fillBox:weakBox withImage:image placeholder:weakPlaceholder];
                });
            }] resume];
        }
    }
    if (node[@"caption"] && node[@"caption"] != [NSNull null]) {
        UIStackView *outer = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:6];
        [outer addArrangedSubview:box];
        [outer addArrangedSubview:DXDshLabel(DXDshString(node[@"caption"]), [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1], DXSecondaryLabelColor())];
        return outer;
    }
    return box;
}

- (void)fillBox:(UIView *)box withImage:(UIImage *)image placeholder:(UILabel *)placeholder {
    placeholder.hidden = YES;
    UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:imageView];
    [NSLayoutConstraint activateConstraints:@[
        [imageView.topAnchor constraintEqualToAnchor:box.topAnchor],
        [imageView.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [imageView.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [imageView.bottomAnchor constraintEqualToAnchor:box.bottomAnchor]
    ]];
}

- (UIView *)emptyStateViewForNode:(NSDictionary *)node {
    UIStackView *stack = [self stackWithAxis:UILayoutConstraintAxisVertical spacing:6];
    stack.alignment = UIStackViewAlignmentCenter;
    UILabel *title = DXDshLabel(DXDshString(node[@"title"]), [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline], DXSecondaryLabelColor());
    title.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:title];
    if (node[@"message"] && node[@"message"] != [NSNull null]) {
        UILabel *message = DXDshLabel(DXDshString(node[@"message"]), [UIFont preferredFontForTextStyle:UIFontTextStyleBody], DXSecondaryLabelColor());
        message.textAlignment = NSTextAlignmentCenter;
        [stack addArrangedSubview:message];
    }
    return stack;
}

- (void)actionControlTapped:(UIControl *)sender {
    NSDictionary *spec = objc_getAssociatedObject(sender, kDXDshActionKey);
    if (![spec[@"id"] isKindOfClass:[NSString class]]) return;
    [self performActionID:spec[@"id"] args:[spec[@"args"] isKindOfClass:[NSDictionary class]] ? spec[@"args"] : nil value:nil];
}

- (void)optionRowTapped:(UIControl *)sender {
    NSDictionary *spec = objc_getAssociatedObject(sender, kDXDshActionKey);
    NSString *optionID = spec[@"id"];
    NSString *value = spec[@"optionValue"];
    if (![optionID isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]]) return;
    BOOL multi = [spec[@"multi"] boolValue];
    NSMutableArray *selected = [spec[@"selected"] isKindOfClass:[NSArray class]] ? [spec[@"selected"] mutableCopy] : [NSMutableArray array];
    id eventValue = nil;
    if (multi) {
        if ([selected containsObject:value]) [selected removeObject:value];
        else [selected addObject:value];
        self.optionOverrides[optionID] = [selected copy];
        eventValue = @{@"value": [selected copy]};
    } else {
        self.optionOverrides[optionID] = value;
        eventValue = @{@"value": value};
    }
    [self render];
    [self performActionID:optionID args:nil value:eventValue];
}

- (void)confirmButtonTapped:(UIButton *)sender {
    NSDictionary *spec = objc_getAssociatedObject(sender, kDXDshActionKey);
    if (![spec[@"id"] isKindOfClass:[NSString class]]) return;
    [self performActionID:spec[@"id"] args:nil value:@{@"confirmed": spec[@"confirmed"] ?: @NO}];
}

- (void)performActionID:(NSString *)actionID args:(NSDictionary *)args value:(id)value {
    NSMutableDictionary *event = [@{@"surface": @"panel", @"id": self.panelID ?: @"", @"action": actionID} mutableCopy];
    if (value) event[@"value"] = value;
    if (args) event[@"args"] = args;
    __weak typeof(self) weak = self;
    [[DXDshPluginHost sharedHost] invokePanelActionForPlugin:self.plugin panelID:self.panelID action:actionID scope:self.scope ?: @{} event:event onPending:^(NSString *label) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DXDshPanelVC *strong = weak;
            if (!strong) return;
            strong.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:strong.spinner];
            [strong.spinner startAnimating];
        });
    } completion:^(NSDictionary *effects) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DXDshPanelVC *strong = weak;
            if (!strong) return;
            [strong.spinner stopAnimating];
            strong.navigationItem.rightBarButtonItem = nil;
            [strong handleEffects:effects];
        });
    }];
}

- (void)handleEffects:(NSDictionary *)effects {
    if (![effects isKindOfClass:[NSDictionary class]]) return;
    NSArray *list = [effects[@"effects"] isKindOfClass:[NSArray class]] ? effects[@"effects"] : @[effects];
    for (id raw in list) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *eff = (NSDictionary *)raw;
        NSString *kind = nil;
        id payload = nil;
        if ([eff[@"type"] isKindOfClass:[NSString class]]) {
            kind = eff[@"type"];
            payload = eff[@"text"] ?: eff[@"value"] ?: eff[@"url"] ?: eff[@"data"] ?: eff[@"patch"];
        } else {
            for (NSString *key in @[@"patch", @"refresh", @"toast", @"copy", @"insert", @"link", @"open", @"command"]) {
                if (eff[key]) {
                    kind = key;
                    payload = eff[key];
                    break;
                }
            }
        }
        if (!kind) continue;
        if ([kind isEqualToString:@"patch"]) {
            if ([payload isKindOfClass:[NSDictionary class]]) {
                for (id key in (NSDictionary *)payload) self.data[key] = ((NSDictionary *)payload)[key];
                [self render];
            }
            continue;
        }
        if ([kind isEqualToString:@"refresh"]) {
            [self reloadViewTree];
            [self startData];
            continue;
        }
        if (self.onEffects) {
            self.onEffects(@{@"effects": @[eff]});
            continue;
        }
        if ([kind isEqualToString:@"copy"]) {
            NSString *text = [payload isKindOfClass:[NSString class]] ? payload : DXDshString(payload);
            [UIPasteboard generalPasteboard].string = text;
        } else if ([kind isEqualToString:@"toast"]) {
            NSString *text = [payload isKindOfClass:[NSString class]] ? payload : DXDshString(payload);
            [self showToast:text];
        } else if ([kind isEqualToString:@"link"]) {
            NSString *text = [payload isKindOfClass:[NSString class]] ? payload : nil;
            NSURL *url = text ? [NSURL URLWithString:text] : nil;
            if (url && ([url.scheme isEqualToString:@"http"] || [url.scheme isEqualToString:@"https"])) {
                [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
            } else {
                [self showToast:@"请在对话中使用此操作"];
            }
        } else {
            [self showToast:@"请在对话中使用此操作"];
        }
    }
}

- (void)showToast:(NSString *)text {
    if (!text.length) return;
    [self.toastLabel removeFromSuperview];
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    label.layer.cornerRadius = 14;
    label.clipsToBounds = YES;
    label.alpha = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [label.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:32],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-32],
        [label.heightAnchor constraintGreaterThanOrEqualToConstant:36]
    ]];
    self.toastLabel = label;
    [UIView animateWithDuration:0.2 animations:^{
        label.alpha = 1;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:1.3 options:0 animations:^{
            label.alpha = 0;
        } completion:^(BOOL done) {
            [label removeFromSuperview];
        }];
    }];
}

@end

UIViewController *DXDshPanelController(DXDshPlugin *plugin, NSDictionary *panelItem, NSDictionary *scope, void (^onEffects)(NSDictionary *effects)) {
    DXDshPanelVC *vc = [DXDshPanelVC new];
    vc.plugin = plugin;
    vc.panelItem = panelItem ?: @{};
    vc.scope = scope ?: @{};
    vc.onEffects = onEffects;
    vc.panelID = [panelItem[@"id"] isKindOfClass:[NSString class]] ? panelItem[@"id"] : @"";
    NSString *title = DXDshLocalized(panelItem[@"title"]) ?: DXDshLocalized(panelItem[@"label"]);
    if (!title.length) title = [plugin localizedTitle];
    vc.title = title.length ? title : @"插件面板";
    return vc;
}
