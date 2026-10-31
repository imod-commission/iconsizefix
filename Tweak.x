#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/runtime.h>

// =========================================================
// 配置域
// =========================================================
static NSString * const kDomain               = @"com.imodcommission.iconsizefix";
static const char * const kPrefsChangedNotifC = "com.imodcommission.iconsizefix.changed";

static const char *k26HomeNotifs[] = {
    "ngkhoi.26home.UpdateIconStyle",
    "ngkhoi.26home.clearCache",
    "ngkhoi.26home.PurgeCaches",
    "ngkhoi.26home.reloadPrefs",
};

// =========================================================
// 私有类声明
// =========================================================
@interface SBIconView : UIView
@end
@interface SBIconImageView : UIView
@end
@interface SBIconLabelView : UIView
@end

// =========================================================
// 全局状态
// =========================================================
static BOOL    g_enabled         = YES;
static CGFloat g_iconScale       = 1.0;
static BOOL    g_hideAppNames    = NO;
static BOOL    g_hideWidgetNames = NO;

static const void *kLabelHiddenByUsKey = &kLabelHiddenByUsKey;

static void LoadPrefs(void) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDomain];
    g_enabled         = [d objectForKey:@"enabled"]    ? [d boolForKey:@"enabled"]    : YES;
    g_iconScale       = [d objectForKey:@"iconScale"]  ? [d floatForKey:@"iconScale"] : 1.0;
    g_hideAppNames    = [d boolForKey:@"hideAppNames"];
    g_hideWidgetNames = [d boolForKey:@"hideWidgetNames"];

    if (g_iconScale < 0.5) g_iconScale = 0.5;
    if (g_iconScale > 1.5) g_iconScale = 1.5;
}

// =========================================================
// 安全工具（彻底抛弃 KVC，防止异常崩溃）
// =========================================================
static BOOL IsWidgetViewSafe(SBIconView *iconView) {
    if (!iconView) return NO;
    Class cls = NSClassFromString(@"SBIconView");
    Ivar iconIvar = class_getInstanceVariable(cls, "_icon");
    if (iconIvar) {
        id icon = object_getIvar(iconView, iconIvar);
        if (icon && [icon isKindOfClass:NSClassFromString(@"SBWidgetIcon")]) {
            return YES;
        }
    }
    return NO;
}

static UIView *GetIconImageViewSafe(SBIconView *iconView) {
    if (!iconView) return nil;
    for (UIView *sub in iconView.subviews) {
        if ([sub isKindOfClass:NSClassFromString(@"SBIconImageView")]) return sub;
        for (UIView *subsub in sub.subviews) {
            if ([subsub isKindOfClass:NSClassFromString(@"SBIconImageView")]) return subsub;
        }
    }
    return nil;
}

static UIView *GetLabelViewSafe(SBIconView *iconView) {
    if (!iconView) return nil;
    for (UIView *sub in iconView.subviews) {
        if ([sub isKindOfClass:NSClassFromString(@"SBIconLabelView")]) return sub;
    }
    return nil;
}

// =========================================================
// 标签可见性
// =========================================================
static void SetLabelHiddenByUs(UIView *labelView, BOOL hide) {
    if (!labelView) return;
    labelView.hidden = hide;
    labelView.alpha  = hide ? 0.0 : 1.0;
    objc_setAssociatedObject(labelView, kLabelHiddenByUsKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL WasLabelHiddenByUs(UIView *labelView) {
    if (!labelView) return NO;
    return [objc_getAssociatedObject(labelView, kLabelHiddenByUsKey) boolValue];
}

static void ApplyLabelVisibility(SBIconView *iconView) {
    if (!iconView) return;

    BOOL isWidget   = IsWidgetViewSafe(iconView);
    BOOL mySwitchOn = g_enabled && (isWidget ? g_hideWidgetNames : g_hideAppNames);

    UIView *labelView = GetLabelViewSafe(iconView);

    if (mySwitchOn) {
        if (labelView) SetLabelHiddenByUs(labelView, YES);
    } else {
        if (labelView && WasLabelHiddenByUs(labelView)) {
            SetLabelHiddenByUs(labelView, NO);
        }
    }
}

// =========================================================
// 图标缩放（底层 transform，防回弹，防背景变大）
// =========================================================
static void ApplyIconScaleToImageView(UIView *iv, SBIconView *iconView) {
    if (!iv || !iconView) return;

    // 跳过小组件
    if (IsWidgetViewSafe(iconView)) {
        if (!CATransform3DIsIdentity(iv.layer.transform)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            iv.layer.transform = CATransform3DIdentity;
            [CATransaction commit];
        }
        return;
    }

    CATransform3D target = CATransform3DIdentity;
    if (g_enabled && g_iconScale != 1.0) {
        target = CATransform3DMakeScale(g_iconScale, g_iconScale, 1.0);
    }
    
    if (!CATransform3DEqualToTransform(iv.layer.transform, target)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        iv.layer.transform = target;
        [CATransaction commit];
    }
}

// =========================================================
// 刷新所有图标
// =========================================================
static void RefreshIconViewsRecursive(UIView *view) {
    if (!view) return;
    if ([view isKindOfClass:NSClassFromString(@"SBIconView")]) {
        SBIconView *iv = (SBIconView *)view;
        UIView *imgV = GetIconImageViewSafe(iv);
        if (imgV) ApplyIconScaleToImageView(imgV, iv);
        ApplyLabelVisibility(iv);
        [view setNeedsLayout];
    }
    for (UIView *sub in view.subviews) {
        RefreshIconViewsRecursive(sub);
    }
}

static void RefreshAllIcons(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *window in ws.windows) {
                RefreshIconViewsRecursive(window);
            }
        }
    });
}

// =========================================================
// Hook 模块
// =========================================================
// 1. 底层兜底，防资源库闪回
%hook SBIconImageView
- (void)layoutSubviews {
    %orig;
    UIView *parent = self.superview;
    while (parent && ![parent isKindOfClass:NSClassFromString(@"SBIconView")]) {
        parent = parent.superview;
    }
    if (parent) {
        ApplyIconScaleToImageView(self, (SBIconView *)parent);
    }
}
- (void)didMoveToWindow {
    %orig;
    UIView *parent = self.superview;
    while (parent && ![parent isKindOfClass:NSClassFromString(@"SBIconView")]) {
        parent = parent.superview;
    }
    if (parent) {
        ApplyIconScaleToImageView(self, (SBIconView *)parent);
    }
}
%end

// 2. 主容器，处理缩放和名字
%hook SBIconView
- (void)prepareForReuse {
    %orig;
    UIView *iv = GetIconImageViewSafe(self);
    if (iv) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        iv.layer.transform = CATransform3DIdentity;
        [CATransaction commit];
    }
}

- (void)layoutSubviews {
    %orig;
    UIView *iv = GetIconImageViewSafe(self);
    if (iv) ApplyIconScaleToImageView(iv, self);
    ApplyLabelVisibility(self);
}

- (void)setIcon:(id)icon {
    %orig;
    UIView *iv = GetIconImageViewSafe(self);
    if (iv) ApplyIconScaleToImageView(iv, self);
    ApplyLabelVisibility(self);
}
%end

// =========================================================
// 初始化
// =========================================================
%ctor {
    NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
    if (![bundleId isEqualToString:@"com.apple.springboard"]) return;

    LoadPrefs();
    %init;

    for (size_t i = 0; i < sizeof(k26HomeNotifs) / sizeof(k26HomeNotifs[0]); i++) {
        int token;
        notify_register_dispatch(k26HomeNotifs[i], &token,
                                 dispatch_get_main_queue(), ^(int t) {
            LoadPrefs();
            RefreshAllIcons();
        });
    }

    int ownToken;
    notify_register_dispatch(kPrefsChangedNotifC, &ownToken,
                             dispatch_get_main_queue(), ^(int t) {
            LoadPrefs();
            RefreshAllIcons();
        });
}