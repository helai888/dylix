#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const DXDshPluginsDidChangeNotification;

@interface DXDshPlugin : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, copy, nullable) NSDictionary *packageJSON;
@property (nonatomic, copy, nullable) NSDictionary *manifest;
@property (nonatomic, copy, nullable) NSString *loadError;
@property (nonatomic, assign) BOOL enabled;
- (nullable NSString *)localizedTitle;
- (nullable NSString *)iconName;
- (NSSet<NSString *> *)wants;
- (NSArray<NSDictionary *> *)itemsForSurface:(NSString *)surface;
- (nullable NSDictionary *)panelItemForID:(NSString *)panelID;
@end

@interface DXDshPluginHost : NSObject
+ (instancetype)sharedHost;
@property (nonatomic, copy, readonly) NSArray<DXDshPlugin *> *plugins;
- (NSString *)pluginsRoot;
- (void)reload;
- (nullable DXDshPlugin *)pluginNamed:(NSString *)name;
- (void)setEnabled:(BOOL)enabled forPlugin:(DXDshPlugin *)plugin;
- (BOOL)removePlugin:(DXDshPlugin *)plugin error:(NSError **)error;
- (BOOL)grantForPlugin:(DXDshPlugin *)plugin want:(NSString *)want;
- (void)setGrant:(BOOL)granted forPlugin:(DXDshPlugin *)plugin want:(NSString *)want;
- (NSArray<DXDshPlugin *> *)enabledPlugins;
- (NSDictionary *)capsForSurface:(NSString *)surface;
- (void)invokeOnForPlugin:(DXDshPlugin *)plugin
                 actionID:(NSString *)actionID
                  surface:(NSString *)surface
                    scope:(NSDictionary *)scope
                onPending:(nullable void (^)(NSString *label))onPending
               completion:(void (^)(NSDictionary * _Nullable effects))completion;
- (nullable void (^)(void))startStripForPlugin:(DXDshPlugin *)plugin
                                        stripID:(NSString *)stripID
                                          scope:(NSDictionary *)scope
                                           emit:(void (^)(NSDictionary *value))emit;
- (nullable NSDictionary *)panelViewForPlugin:(DXDshPlugin *)plugin
                                      panelID:(NSString *)panelID
                                        scope:(NSDictionary *)scope;
- (nullable void (^)(void))startPanelDataForPlugin:(DXDshPlugin *)plugin
                                            panelID:(NSString *)panelID
                                              scope:(NSDictionary *)scope
                                               emit:(void (^)(NSDictionary *data))emit;
- (void)invokePanelActionForPlugin:(DXDshPlugin *)plugin
                           panelID:(NSString *)panelID
                            action:(NSString *)action
                             scope:(NSDictionary *)scope
                             event:(NSDictionary *)event
                         onPending:(nullable void (^)(NSString *label))onPending
                        completion:(void (^)(NSDictionary * _Nullable effects))completion;
- (nullable NSString *)lastErrorForPlugin:(DXDshPlugin *)plugin;
@end

UIViewController *DXDshPluginsController(void);
UIViewController *DXDshPanelController(DXDshPlugin *plugin, NSDictionary *panelItem, NSDictionary *scope, void (^ _Nullable onEffects)(NSDictionary *effects));

NS_ASSUME_NONNULL_END
