// FBQuickTweak v3.11
// Chạm nút = bật/tắt tự cuộn | Nhấn giữ = menu | Kéo = di chuyển nút
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

#if __has_include("Profiles.h")
#import "Profiles.h"
#else
static inline NSString *FBQCurrentProfile(void) {
    NSString *p = [[NSUserDefaults standardUserDefaults] stringForKey:@"fbq.profile"];
    return p.length ? p : @"default";
}
static inline NSArray<NSString *> *FBQProfileList(void) {
    NSArray *list = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fbq.profileList"];
    return list.count ? list : @[FBQCurrentProfile()];
}
static inline NSString *FBQSanitizeProfileName(NSString *name) {
    if (!name.length) return nil;
    NSString *trimmed = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_-"];
    if ([trimmed rangeOfCharacterFromSet:[allowed invertedSet]].location != NSNotFound) return nil;
    return trimmed.length ? trimmed : nil;
}
static inline BOOL FBQCreateProfile(NSString *name) {
    NSString *s = FBQSanitizeProfileName(name);
    if (!s) return NO;
    NSMutableArray *list = [NSMutableArray arrayWithArray:FBQProfileList()];
    if (![list containsObject:s]) {
        [list addObject:s];
        [[NSUserDefaults standardUserDefaults] setObject:list forKey:@"fbq.profileList"];
    }
    return YES;
}
static inline BOOL FBQSwitchProfile(NSString *name, NSString **error) {
    NSString *s = FBQSanitizeProfileName(name);
    if (!s) {
        if (error) *error = @"Tên profile không hợp lệ";
        return NO;
    }
    FBQCreateProfile(s);
    [[NSUserDefaults standardUserDefaults] setObject:s forKey:@"fbq.profile"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    return YES;
}
static inline BOOL FBQDeleteProfile(NSString *name) {
    if ([name isEqualToString:FBQCurrentProfile()]) return NO;
    NSMutableArray *list = [NSMutableArray arrayWithArray:FBQProfileList()];
    [list removeObject:name];
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:@"fbq.profileList"];
    return YES;
}
#endif

static double Rand01(void) { return arc4random_uniform(10000) / 10000.0; }

#pragma mark - Cài đặt

static NSUserDefaults *Defs(void) { return NSUserDefaults.standardUserDefaults; }
static double CfgMin(void)      { return [Defs() doubleForKey:@"fbq.min"]; }
static double CfgMax(void)      { return [Defs() doubleForKey:@"fbq.max"]; }
static double CfgChance(void)   { return [Defs() doubleForKey:@"fbq.chance"]; }
static NSInteger CfgLimit(void) { return [Defs() integerForKey:@"fbq.limit"]; }

// Cache formatter + locale cố định để không bị đổi theo lịch/ngôn ngữ máy
static NSString *TodayKey(void) {
    static NSDateFormatter *f; static dispatch_once_t t;
    dispatch_once(&t, ^{
        f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        f.dateFormat = @"yyyyMMdd";
    });
    return [f stringFromDate:NSDate.date];
}
static NSInteger LikesToday(void) {
    if (![[Defs() stringForKey:@"fbq.day"] isEqualToString:TodayKey()]) {
        [Defs() setObject:TodayKey() forKey:@"fbq.day"]; [Defs() setInteger:0 forKey:@"fbq.likes"];
    }
    return [Defs() integerForKey:@"fbq.likes"];
}
static void BumpLikes(void)  { [Defs() setInteger:LikesToday() + 1 forKey:@"fbq.likes"]; }
static void ResetLikes(void) { [Defs() setInteger:0 forKey:@"fbq.likes"]; }

static NSInteger CfgFriendLimit(void) { return [Defs() integerForKey:@"fbq.flimit"]; }
static NSInteger FriendsToday(void) {
    if (![[Defs() stringForKey:@"fbq.fday"] isEqualToString:TodayKey()]) {
        [Defs() setObject:TodayKey() forKey:@"fbq.fday"]; [Defs() setInteger:0 forKey:@"fbq.friends"];
    }
    return [Defs() integerForKey:@"fbq.friends"];
}
static void BumpFriends(void) { [Defs() setInteger:FriendsToday() + 1 forKey:@"fbq.friends"]; }

#pragma mark - Helpers

static NSString *Norm(NSString *s) { return [[s precomposedStringWithCanonicalMapping] lowercaseString] ?: @""; }

static UIWindow *HostWindow(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        if (sc.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) return w;
    }
    return nil;
}

static UIViewController *TopVC(void) {
    UIViewController *vc = HostWindow().rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static void CollectViews(UIView *v, NSMutableArray<UIView *> *out) {
    if (v.hidden || v.alpha < 0.01) return;
    [out addObject:v];
    for (UIView *s in v.subviews) CollectViews(s, out);
}

static UIScrollView *BestScrollView(UIWindow *win) {
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);
    UIScrollView *best = nil; CGFloat bestArea = 0;
    for (UIView *v in all) {
        if (![v isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *sv = (UIScrollView *)v;
        if (!sv.scrollEnabled) continue;
        if (sv.contentSize.height < sv.bounds.size.height * 1.2) continue;
        if (sv.contentSize.width > sv.bounds.size.width * 1.1) continue;
        CGRect r = CGRectIntersection([sv convertRect:sv.bounds toView:win], win.bounds);
        CGFloat area = r.size.width * r.size.height;
        if (area > bestArea) { bestArea = area; best = sv; }
    }
    return best;
}

#pragma mark - Video (AVPlayerLayer)

static void CollectPlayerLayers(CALayer *l, NSMutableArray<AVPlayerLayer *> *out) {
    if ([l isKindOfClass:AVPlayerLayer.class]) [out addObject:(AVPlayerLayer *)l];
    for (CALayer *s in l.sublayers) CollectPlayerLayers(s, out);
}

static CGFloat VisibleArea(UIWindow *win, CALayer *l) {
    CGRect r = CGRectIntersection([win.layer convertRect:l.bounds fromLayer:l], win.bounds);
    return r.size.width * r.size.height;
}

static AVPlayer *VisiblePlayer(UIWindow *win) {
    NSMutableArray<AVPlayerLayer *> *ls = [NSMutableArray array];
    CollectPlayerLayers(win.layer, ls);
    AVPlayer *best = nil; CGFloat bestArea = 0;
    for (AVPlayerLayer *l in ls) {
        if (!l.player || l.hidden) continue;
        CGFloat a = VisibleArea(win, l);
        if (a > bestArea) { bestArea = a; best = l.player; }
    }
    return bestArea > 20000 ? best : nil;
}

#pragma mark - Ẩn bài tài trợ / gợi ý

static NSArray<NSString *> *Markers(void) {
    return @[@"được tài trợ", @"sponsored", @"gợi ý cho bạn", @"suggested for you", @"đề xuất cho bạn"];
}

static BOOL HasMarker(UIView *v, UIView *cell, int depth) {
    if (depth > 40) return NO;
    NSString *l = v.accessibilityLabel;
    if (l.length && l.length < 100) {
        CGRect r = [v convertRect:v.bounds toView:cell];
        if (r.origin.y < 90) {
            NSString *n = Norm(l);
            for (NSString *m in Markers()) if ([n containsString:m]) return YES;
        }
    }
    for (UIView *s in v.subviews) if (HasMarker(s, cell, depth + 1)) return YES;
    return NO;
}

static UICollectionView *FindFeed(UIView *v, int depth) {
    if (depth > 30) return nil;
    if ([v isKindOfClass:UICollectionView.class] && [v.accessibilityIdentifier isEqualToString:@"feed-table"])
        return (UICollectionView *)v;
    for (UIView *s in v.subviews) { UICollectionView *r = FindFeed(s, depth + 1); if (r) return r; }
    return nil;
}

static void HideSponsored(UIWindow *win, BOOL on) {
    UICollectionView *cv = FindFeed(win, 0); if (!cv) return;
    for (UICollectionViewCell *c in cv.visibleCells) {
        BOOL m = on && HasMarker(c, c, 0);
        if (c.hidden != m) c.hidden = m;
    }
}

#pragma mark - Dump

static NSString *Clip(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return s.length > 80 ? [[s substringToIndex:80] stringByAppendingString:@"…"] : s;
}

static void DumpView(UIView *v, int depth, NSMutableString *out, NSUInteger *count, UIView *skip) {
    if (v == skip || v.hidden || v.alpha < 0.01 || *count > 6000 || depth > 60) return;
    (*count)++;
    CGRect r = [v convertRect:v.bounds toView:v.window];
    NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)depth * 2 withString:@" " startingAtIndex:0];
    NSMutableString *line = [NSMutableString stringWithFormat:@"%@%@ [%.0f,%.0f %.0fx%.0f]",
        pad, NSStringFromClass(v.class), r.origin.x, r.origin.y, r.size.width, r.size.height];
    if (v.isAccessibilityElement) [line appendString:@" AX"];
    if (v.accessibilityLabel.length) [line appendFormat:@" label=\"%@\"", Clip(v.accessibilityLabel)];
    if (v.accessibilityIdentifier.length) [line appendFormat:@" id=\"%@\"", Clip(v.accessibilityIdentifier)];
    if (v.accessibilityTraits & UIAccessibilityTraitSelected) [line appendString:@" SELECTED"];
    if ([v isKindOfClass:UIControl.class]) [line appendString:@" CONTROL"];
    [out appendFormat:@"%@\n", line];
    for (UIView *s in v.subviews) DumpView(s, depth + 1, out, count, skip);
}

static NSURL *WriteDump(UIView *skip) {
    UIWindow *w = HostWindow(); if (!w) return nil;
    NSMutableString *out = [NSMutableString stringWithFormat:@"FBQuick dump %@\nBundle: %@  v%@\n\n",
        NSDate.date, NSBundle.mainBundle.bundleIdentifier,
        NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]];
    NSUInteger count = 0;
    DumpView(w, 0, out, &count, skip);

    [out appendString:@"\n== PLAYER LAYERS ==\n"];
    NSMutableArray<AVPlayerLayer *> *ls = [NSMutableArray array];
    CollectPlayerLayers(w.layer, ls);
    for (AVPlayerLayer *l in ls) {
        AVPlayer *p = l.player; AVAsset *as = p.currentItem.asset;
        NSString *u = @"(không phải URL asset)";
        if ([as isKindOfClass:AVURLAsset.class]) {
            NSURL *url = ((AVURLAsset *)as).URL;
            u = [NSString stringWithFormat:@"%@://%@%@", url.scheme, url.host, url.path];
        }
        [out appendFormat:@"area=%.0f rate=%.2f dur=%.1f cur=%.1f asset=%@ url=%@\n",
            VisibleArea(w, l), p.rate, CMTimeGetSeconds(p.currentItem.duration), CMTimeGetSeconds(p.currentTime),
            NSStringFromClass(as.class), u];
    }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"fbq_dump_%d.txt", (int)NSDate.date.timeIntervalSince1970]];
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return [NSURL fileURLWithPath:path];
}

#pragma mark - Nhận diện nút Thích & Bạn chung

static BOOL IsLikeCandidate(NSString *ident, NSString *label, UIAccessibilityTraits traits) {
    if (traits & UIAccessibilityTraitSelected) return NO;
    NSString *l = Norm(label);
    for (NSString *bad in @[@"đã thích", @"bỏ thích", @"liked", @"unlike"])
        if ([l hasPrefix:Norm(bad)]) return NO;
    if ([ident isEqualToString:@"cell-ufi-like-button"]) return YES;
    return [l hasPrefix:Norm(@"thích")] || [l hasPrefix:@"like"];
}

static NSInteger CountToday(NSString *dayKey, NSString *key) {
    if (![[Defs() stringForKey:dayKey] isEqualToString:TodayKey()]) {
        [Defs() setObject:TodayKey() forKey:dayKey]; [Defs() setInteger:0 forKey:key];
    }
    return [Defs() integerForKey:key];
}

static BOOL IsJoinGroupLabel(NSString *label) {
    NSString *l = Norm(label); if (!l.length) return NO;
    for (NSString *bad in @[@"hủy", @"huỷ", @"cancel", @"rời", @"leave", @"chờ", @"pending", @"đã ",
                            @"cuộc gọi", @"call", @"phòng", @"room", @"sự kiện", @"event", @"live", @"trực tiếp"])
        if ([l containsString:Norm(bad)]) return NO;
    return [l hasPrefix:Norm(@"tham gia")] || [l hasPrefix:@"join"];
}

static BOOL IsAddFriendLabel(NSString *label) {
    NSString *l = Norm(label); if (!l.length) return NO;
    for (NSString *bad in @[@"hủy", @"huỷ", @"cancel", @"đã gửi", @"sent", @"gỡ", @"remove"])
        if ([l containsString:Norm(bad)]) return NO;
    for (NSString *ok in @[@"thêm bạn bè", @"add friend", @"kết bạn"])
        if ([l hasPrefix:Norm(ok)]) return YES;
    return NO;
}

// Hỗ trợ: "N bạn chung", "N người bạn chung", "N mutual friend(s)"
static NSInteger ExtractMutualFromString(NSString *s) {
    if (!s.length) return -1;
    NSString *n = Norm(s);
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression
            regularExpressionWithPattern:@"(\\d+)\\s*(người\\s*)?(bạn chung|mutual\\s*friend)"
                                 options:NSRegularExpressionCaseInsensitive
                                   error:nil];
    });
    NSTextCheckingResult *m = [re firstMatchInString:n options:0 range:NSMakeRange(0, n.length)];
    if (!m || m.numberOfRanges < 2) return -1;
    NSString *numStr = [n substringWithRange:[m rangeAtIndex:1]];
    return numStr.integerValue;
}

// visited: tránh duyệt một đối tượng nhiều lần (accessibilityElements + subviews)
static void CollectStringsDeep(id obj, NSMutableArray<NSString *> *out, NSHashTable *visited, int depth) {
    if (!obj || depth > 25) return;
    if ([visited containsObject:obj]) return;
    [visited addObject:obj];

    if ([obj respondsToSelector:@selector(accessibilityLabel)]) {
        NSString *l = [obj accessibilityLabel];
        if (l.length) [out addObject:l];
    }
    if ([obj isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)obj).text;
        if (t.length) [out addObject:t];
    }
    if ([obj respondsToSelector:@selector(accessibilityElements)]) {
        NSArray *elems = [obj accessibilityElements];
        for (id el in elems) CollectStringsDeep(el, out, visited, depth + 1);
    }
    if ([obj isKindOfClass:UIView.class]) {
        for (UIView *sub in ((UIView *)obj).subviews) {
            CollectStringsDeep(sub, out, visited, depth + 1);
        }
    }
}

static UIView *FindFriendCellContainer(UIView *btn, UIWindow *win) {
    UIView *cur = btn.superview;
    UIView *fallback = btn.superview;
    int steps = 0;
    while (cur && cur != win && steps < 14) {
        NSString *aid = cur.accessibilityIdentifier ?: @"";
        if ([aid hasPrefix:@"friends-home-pymk-"] || [aid hasPrefix:@"friends-home-request-"]) {
            return cur;
        }
        CGRect r = [cur convertRect:cur.bounds toView:win];
        if (r.size.width >= win.bounds.size.width * 0.85 && r.size.height >= 70 && r.size.height <= 220) {
            fallback = cur;
        }
        cur = cur.superview;
        steps++;
    }
    return fallback;
}

static NSInteger MutualCountForAddButton(UIView *btn, UIWindow *win) {
    UIView *container = FindFriendCellContainer(btn, win);
    if (!container) return 0;
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CollectStringsDeep(container, texts, visited, 0);
    NSInteger best = 0;
    for (NSString *t in texts) {
        NSInteger c = ExtractMutualFromString(t);
        if (c > best) best = c;
    }
    return best;
}

#pragma mark - Controller

@interface FBQController : NSObject
@property (nonatomic) BOOL running, likeMode, speedTouched, batchFriendRunning;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) NSInteger batchFriendRemaining, batchFriendScrollTries;
@property (nonatomic) CFTimeInterval lastScroll;
@property (nonatomic, strong) NSMutableSet<NSString *> *triedFriendKeys;
@property (nonatomic, strong) UIButton *button, *friendButton, *groupButton;
+ (instancetype)shared;
- (void)install;
@end

@implementation FBQController

+ (instancetype)shared {
    static FBQController *c; static dispatch_once_t t;
    dispatch_once(&t, ^{ c = [FBQController new]; });
    return c;
}

- (void)install {
    [Defs() registerDefaults:@{ @"fbq.min": @4.0, @"fbq.max": @9.0, @"fbq.chance": @35.0, @"fbq.limit": @40,
                                @"fbq.hide": @NO, @"fbq.friendBtn": @NO, @"fbq.groupBtn": @NO,
                                @"fbq.glimit": @10, @"fbq.flimit": @15, @"fbq.reelsWait": @YES, @"fbq.speed": @1.0 }];
    [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        UIWindow *w = HostWindow(); if (!w) return;
        if (!self.button) [self buildButton];
        if (self.button.superview != w) [w addSubview:self.button];
        [w bringSubviewToFront:self.button];
        if ([Defs() boolForKey:@"fbq.friendBtn"]) {
            if (!self.friendButton) [self buildFriendButton];
            if (self.friendButton.superview != w) [w addSubview:self.friendButton];
            [w bringSubviewToFront:self.friendButton];
        } else if (self.friendButton.superview) {
            [self.friendButton removeFromSuperview];
        }
        if ([Defs() boolForKey:@"fbq.groupBtn"]) {
            if (!self.groupButton) [self buildGroupButton];
            if (self.groupButton.superview != w) [w addSubview:self.groupButton];
            [w bringSubviewToFront:self.groupButton];
        } else if (self.groupButton.superview) {
            [self.groupButton removeFromSuperview];
        }
        [self applySpeed:w];
    }];

    // Quét ẩn bài tài trợ nhanh hơn (0.25s) để giảm nháy khi cell được tái sử dụng
    [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        if (![Defs() boolForKey:@"fbq.hide"]) return;
        UIWindow *w = HostWindow(); if (!w) return;
        HideSponsored(w, YES);
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self toast:[NSString stringWithFormat:@"Profile: %@", FBQCurrentProfile()]];
    });
}

- (void)applySpeed:(UIWindow *)w {
    double sp = [Defs() doubleForKey:@"fbq.speed"];
    if (fabs(sp - 1.0) < 0.01 && !self.speedTouched) return;
    NSMutableArray<AVPlayerLayer *> *ls = [NSMutableArray array];
    CollectPlayerLayers(w.layer, ls);
    for (AVPlayerLayer *l in ls) {
        AVPlayer *p = l.player;
        if (!p || p.timeControlStatus != AVPlayerTimeControlStatusPlaying) continue;
        if (fabs(p.rate - sp) > 0.01) p.rate = (float)sp;
    }
    self.speedTouched = fabs(sp - 1.0) > 0.01;
}

- (void)buildGroupButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 64, 340, 48, 48);
    b.layer.cornerRadius = 24;
    b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [b setTitle:@"👥+" forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:16];
    [b addTarget:self action:@selector(joinGroupOnce) forControlEvents:UIControlEventTouchUpInside];
    [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)]];
    self.groupButton = b;
}

- (void)buildFriendButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 64, 280, 48, 48);
    b.layer.cornerRadius = 24;
    b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [b setTitle:@"👤+" forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:16];
    [b addTarget:self action:@selector(promptAddFriendsBatch) forControlEvents:UIControlEventTouchUpInside];
    [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)]];
    self.friendButton = b;
}

- (void)buildButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 64, 220, 48, 48);
    b.layer.cornerRadius = 24;
    b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [b addTarget:self action:@selector(onTap) forControlEvents:UIControlEventTouchUpInside];
    [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLong:)]];
    [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)]];
    self.button = b;
    [self refreshTitle];
}

- (void)refreshTitle {
    NSString *t = self.running ? @"⏸" : @"▶︎";
    if (self.likeMode) t = [t stringByAppendingString:@"♥"];
    [self.button setTitle:t forState:UIControlStateNormal];
    self.button.titleLabel.font = [UIFont systemFontOfSize:self.likeMode ? 16 : 20];
}

- (void)setRunning:(BOOL)running {
    _running = running; self.generation++; [self refreshTitle];
    if (running) [self scheduleNext];
}

- (void)onTap { self.running = !self.running; }

- (void)onLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self showMenu];
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view; CGPoint p = [g translationInView:v.superview];
    v.center = CGPointMake(v.center.x + p.x, v.center.y + p.y);
    [g setTranslation:CGPointZero inView:v.superview];
}

- (void)toast:(NSString *)text {
    UIWindow *w = HostWindow(); if (!w) return;
    UILabel *l = [UILabel new];
    l.text = text; l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    l.layer.cornerRadius = 10; l.clipsToBounds = YES;
    CGFloat wd = MIN(w.bounds.size.width - 40, [l sizeThatFits:CGSizeMake(300, 28)].width + 24);
    l.frame = CGRectMake((w.bounds.size.width - wd) / 2, w.bounds.size.height - 150, wd, 28);
    [w addSubview:l];
    [UIView animateWithDuration:0.4 delay:1.6 options:0 animations:^{ l.alpha = 0; }
                     completion:^(BOOL f) { [l removeFromSuperview]; }];
}

#pragma mark Menu

- (void)addToggle:(NSString *)title key:(NSString *)key to:(UIAlertController *)a {
    NSString *t = [NSString stringWithFormat:@"%@: %@", title, [Defs() boolForKey:key] ? @"BẬT" : @"TẮT"];
    [a addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        [Defs() setBool:![Defs() boolForKey:key] forKey:key];
    }]];
}

- (void)showMenu {
    self.running = NO;
    self.batchFriendRunning = NO;
    NSString *msg = [NSString stringWithFormat:@"Like hôm nay: %ld/%ld", (long)LikesToday(), (long)CfgLimit()];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"FBQuick" message:msg
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    a.popoverPresentationController.sourceView = self.button;
    a.popoverPresentationController.sourceRect = self.button.bounds;

    [a addAction:[UIAlertAction actionWithTitle:(self.likeMode ? @"Tự Like: BẬT" : @"Tự Like: TẮT")
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        self.likeMode = !self.likeMode; [self refreshTitle];
    }]];
    [self addToggle:@"Ẩn bài tài trợ/gợi ý" key:@"fbq.hide" to:a];
    [self addToggle:@"Reels: chờ hết video rồi lướt" key:@"fbq.reelsWait" to:a];
    [self addToggle:@"Nút kết bạn nổi (👤+)" key:@"fbq.friendBtn" to:a];
    [self addToggle:@"Nút tham gia nhóm nổi (👥+)" key:@"fbq.groupBtn" to:a];
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Profile: %@ (đổi)…", FBQCurrentProfile()]
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self showProfiles]; }]];

    double sp = [Defs() doubleForKey:@"fbq.speed"];
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Tốc độ video: %gx (đổi)", sp]
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSArray *opts = @[@1.0, @1.25, @1.5, @2.0, @0.75];
        NSUInteger i = 0;
        for (NSUInteger k = 0; k < opts.count; k++) if (fabs([opts[k] doubleValue] - sp) < 0.01) i = k;
        double nx = [opts[(i + 1) % opts.count] doubleValue];
        [Defs() setDouble:nx forKey:@"fbq.speed"];
        [self toast:[NSString stringWithFormat:@"Tốc độ video: %gx", nx]];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cài đặt số (thời gian, xác suất, giới hạn)…"
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self showNumbers]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Dump cây view (gửi cho dev)" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSURL *url = WriteDump(self.button); if (!url) return;
            UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
            s.popoverPresentationController.sourceView = self.button;
            [TopVC() presentViewController:s animated:YES completion:nil];
        });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đặt lại bộ đếm Like" style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) { ResetLikes(); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (void)showNumbers {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Cài đặt số" message:nil
                                                        preferredStyle:UIAlertControllerStyleAlert];
    NSArray *fields = @[
        @[@"Chờ tối thiểu (giây)", [NSString stringWithFormat:@"%g", CfgMin()]],
        @[@"Chờ tối đa (giây)",    [NSString stringWithFormat:@"%g", CfgMax()]],
        @[@"Xác suất Like (%)",    [NSString stringWithFormat:@"%g", CfgChance()]],
        @[@"Giới hạn Like/ngày",   [NSString stringWithFormat:@"%ld", (long)CfgLimit()]],
        @[@"Giới hạn kết bạn/ngày", [NSString stringWithFormat:@"%ld", (long)[Defs() integerForKey:@"fbq.flimit"]]],
        @[@"Giới hạn tham gia nhóm/ngày", [NSString stringWithFormat:@"%ld", (long)[Defs() integerForKey:@"fbq.glimit"]]],
    ];
    for (NSArray *f in fields) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = f[0]; tf.text = f[1]; tf.keyboardType = UIKeyboardTypeDecimalPad;
        }];
    }
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *s = wa; if (!s) return;
        double mn = MAX(1.0, s.textFields[0].text.doubleValue);
        double mx = MAX(mn + 0.5, s.textFields[1].text.doubleValue);
        double ch = MIN(100.0, MAX(0.0, s.textFields[2].text.doubleValue));
        NSInteger lim = MIN(500, MAX(0, s.textFields[3].text.integerValue));
        NSInteger fl = MIN(200, MAX(0, s.textFields[4].text.integerValue));
        NSInteger gl = MIN(200, MAX(0, s.textFields[5].text.integerValue));
        [Defs() setDouble:mn forKey:@"fbq.min"]; [Defs() setDouble:mx forKey:@"fbq.max"];
        [Defs() setDouble:ch forKey:@"fbq.chance"]; [Defs() setInteger:lim forKey:@"fbq.limit"];
        [Defs() setInteger:fl forKey:@"fbq.flimit"]; [Defs() setInteger:gl forKey:@"fbq.glimit"];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

#pragma mark Profile

- (void)showProfiles {
    NSString *cur = FBQCurrentProfile();
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Profile"
        message:@"Mỗi profile có dữ liệu và đăng nhập riêng. Khi đổi, app sẽ thoát, bạn mở lại để dùng."
        preferredStyle:UIAlertControllerStyleActionSheet];
    a.popoverPresentationController.sourceView = self.button;
    for (NSString *p in FBQProfileList()) {
        if ([p isEqualToString:cur]) {
            [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"✓ %@ (đang dùng)", p]
                                                  style:UIAlertActionStyleDefault handler:nil]];
        } else {
            [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Chuyển sang: %@", p]
                                                  style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self confirmSwitch:p]; }]];
        }
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Tạo profile mới…" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) { [self promptNewProfile]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá profile…" style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) { [self showDeleteProfiles]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (void)confirmSwitch:(NSString *)p {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Chuyển sang \"%@\"?", p]
        message:@"App sẽ thoát. Hãy mở lại Facebook. Profile mới sẽ ở trạng thái chưa đăng nhập."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Chuyển" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self doSwitch:p]; }]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (void)doSwitch:(NSString *)p {
    NSString *err = nil;
    if (!FBQSwitchProfile(p, &err)) { [self toast:err ?: @"Lỗi chuyển profile"]; return; }
    [self toast:@"Đã chuyển. Đang thoát…"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ exit(0); });
}

- (void)promptNewProfile {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tạo profile mới" message:@"Chỉ dùng chữ thường, số, _ và -"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"vd: acc2"; }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Tạo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *s = wa; if (!s) return;
        NSString *n = FBQSanitizeProfileName(s.textFields[0].text);
        if (!n || !FBQCreateProfile(n)) { [self toast:@"Tên không hợp lệ"]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self confirmSwitch:n]; });
    }]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (void)showDeleteProfiles {
    NSString *cur = FBQCurrentProfile();
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá profile" message:@"Dữ liệu và phiên đăng nhập trong profile sẽ mất."
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    a.popoverPresentationController.sourceView = self.button;
    for (NSString *p in FBQProfileList()) {
        if ([p isEqualToString:cur]) continue;
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Xoá: %@", p] style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *x) {
            UIAlertController *c = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá \"%@\"?", p]
                message:@"Không thể hoàn tác." preferredStyle:UIAlertControllerStyleAlert];
            [c addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            [c addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *y) {
                [self toast:FBQDeleteProfile(p) ? @"Đã xoá profile" : @"Không xoá được"];
            }]];
            [TopVC() presentViewController:c animated:YES completion:nil];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

#pragma mark Vòng lặp

- (void)scheduleNext {
    if (!self.running) return;
    NSUInteger gen = self.generation;
    UIWindow *w = HostWindow();
    UIScrollView *sv = w ? BestScrollView(w) : nil;
    BOOL reels = [Defs() boolForKey:@"fbq.reelsWait"] && sv.isPagingEnabled;
    NSTimeInterval d = reels ? 0.4 : CfgMin() + (CfgMax() - CfgMin()) * Rand01();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.running || gen != self.generation) return;
        [self tickReels:reels];
        [self scheduleNext];
    });
}

- (void)tickReels:(BOOL)reels {
    UIWindow *win = HostWindow(); if (!win) return;
    UIScrollView *sv = BestScrollView(win); if (!sv) return;
    if (sv.isTracking || sv.isDragging || sv.isDecelerating) return;

    CFTimeInterval now = CACurrentMediaTime();
    if (reels) {
        if (now - self.lastScroll < 1.5) return;
        AVPlayer *p = VisiblePlayer(win);
        double dur = p ? CMTimeGetSeconds(p.currentItem.duration) : NAN;
        if (isfinite(dur) && dur > 0) {
            if (dur - CMTimeGetSeconds(p.currentTime) > 0.9) return;
        } else if (now - self.lastScroll < MAX(CfgMin(), 6.0)) {
            return;
        }
    }

    CGFloat h = sv.bounds.size.height;
    CGFloat step = sv.isPagingEnabled ? h : h * (0.6 + 0.3 * Rand01());
    CGFloat maxY = sv.contentSize.height + sv.adjustedContentInset.bottom - h;
    CGFloat y = MIN(sv.contentOffset.y + step, maxY);
    if (y <= sv.contentOffset.y + 1) return;
    self.lastScroll = now;

    [UIView animateWithDuration:0.6 delay:0 options:UIViewAnimationOptionCurveEaseInOut
                     animations:^{ sv.contentOffset = CGPointMake(sv.contentOffset.x, y); }
                     completion:nil];

    if (self.likeMode && !reels && Rand01() * 100.0 < CfgChance() && LikesToday() < CfgLimit()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.9 + Rand01()) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ if (self.running) [self tryLike]; });
    }
}

#pragma mark Kết bạn hàng loạt (ưu tiên bạn chung cao -> không có bạn chung -> đủ số lượng)

- (void)promptAddFriendsBatch {
    if (self.batchFriendRunning) {
        self.batchFriendRunning = NO;
        [self toast:@"Đã dừng tự kết bạn"];
        return;
    }
    NSInteger leftDaily = CfgFriendLimit() - FriendsToday();
    if (leftDaily <= 0) {
        [self toast:[NSString stringWithFormat:@"Đã đủ giới hạn %ld/ngày", (long)CfgFriendLimit()]];
        return;
    }

    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:@"Kết bạn hàng loạt"
                       message:[NSString stringWithFormat:@"Ưu tiên bạn chung cao, hết sẽ kết người không có bạn chung.\nCòn lại hôm nay: %ld/%ld",
                                (long)leftDaily, (long)CfgFriendLimit()]
                preferredStyle:UIAlertControllerStyleAlert];

    NSInteger defCount = MIN((NSInteger)5, leftDaily);
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Nhập số lượng muốn kết (vd: 5)";
        tf.text = [NSString stringWithFormat:@"%ld", (long)defCount];
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];

    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bắt đầu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
        UIAlertController *s = wa; if (!s) return;
        NSInteger want = s.textFields.firstObject.text.integerValue;
        if (want <= 0) {
            [self toast:@"Số lượng phải lớn hơn 0"];
            return;
        }
        self.batchFriendRunning = YES;
        self.batchFriendRemaining = MIN(want, leftDaily);
        self.batchFriendScrollTries = 0;
        self.triedFriendKeys = [NSMutableSet set];
        [self stepBatchAddFriends];
    }]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (NSString *)candidateKeyForButton:(UIView *)btn win:(UIWindow *)win {
    UIView *cell = FindFriendCellContainer(btn, win);
    if (cell.accessibilityIdentifier.length) return cell.accessibilityIdentifier;
    CGRect r = [btn convertRect:btn.bounds toView:win];
    return [NSString stringWithFormat:@"%@|%.0f|%.0f", btn.accessibilityLabel ?: @"", r.origin.x, r.origin.y];
}

- (void)stepBatchAddFriends {
    if (!self.batchFriendRunning) return;
    if (self.batchFriendRemaining <= 0 || FriendsToday() >= CfgFriendLimit()) {
        self.batchFriendRunning = NO;
        [self toast:[NSString stringWithFormat:@"Hoàn tất! Hôm nay: %ld/%ld", (long)FriendsToday(), (long)CfgFriendLimit()]];
        return;
    }

    UIWindow *win = HostWindow();
    if (!win) { self.batchFriendRunning = NO; return; }

    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);

    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(100, 0, 60, 0));
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];

    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!(v.isAccessibilityElement || [v isKindOfClass:UIControl.class])) continue;
        if (!IsAddFriendLabel(v.accessibilityLabel)) continue;

        CGRect r = [v convertRect:v.bounds toView:win];
        CGPoint c = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
        if (!CGRectContainsPoint(zone, c)) continue;

        NSString *key = [self candidateKeyForButton:v win:win];
        if ([self.triedFriendKeys containsObject:key]) continue;

        NSInteger mutual = MutualCountForAddButton(v, win);
        [candidates addObject:@{
            @"view": v,
            @"key": key,
            @"mutual": @(mutual),
            @"y": @(c.y)
        }];
    }

    [candidates sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger ma = [a[@"mutual"] integerValue];
        NSInteger mb = [b[@"mutual"] integerValue];
        if (ma != mb) return (ma > mb) ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"y"] compare:b[@"y"]];
    }];

    NSDictionary *pick = candidates.firstObject;
    if (!pick) {
        UIScrollView *sv = BestScrollView(win);
        CGFloat maxY = sv ? (sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.size.height) : 0;
        if (sv && self.batchFriendScrollTries < 12 && sv.contentOffset.y < maxY - 2) {
            self.batchFriendScrollTries++;
            CGFloat nextY = MIN(sv.contentOffset.y + sv.bounds.size.height * 0.75, maxY);
            [UIView animateWithDuration:0.45 animations:^{
                sv.contentOffset = CGPointMake(sv.contentOffset.x, nextY);
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self stepBatchAddFriends];
            });
        } else {
            self.batchFriendRunning = NO;
            [self toast:[NSString stringWithFormat:@"Hết danh sách gợi ý (còn thiếu %ld)", (long)self.batchFriendRemaining]];
        }
        return;
    }

    self.batchFriendScrollTries = 0;
    UIView *best = pick[@"view"];
    NSString *key = pick[@"key"];
    NSInteger mutual = [pick[@"mutual"] integerValue];
    [self.triedFriendKeys addObject:key];

    NSString *before = best.accessibilityLabel ?: @"";
    BOOL ok = [best accessibilityActivate];
    if (!ok && [best isKindOfClass:UIControl.class]) {
        [(UIControl *)best sendActionsForControlEvents:UIControlEventTouchUpInside];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.batchFriendRunning) return;
        BOOL changed = best.window == nil || best.hidden ||
                       ![before isEqualToString:best.accessibilityLabel ?: @""];
        if (changed) {
            BumpFriends();
            self.batchFriendRemaining--;
            [self toast:[NSString stringWithFormat:@"Đã gửi (%ld bạn chung) • Còn %ld",
                         (long)mutual, (long)self.batchFriendRemaining]];
        }
        double delay = 0.8 + Rand01() * 0.9;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self stepBatchAddFriends];
        });
    });
}

#pragma mark Tham gia nhóm

- (void)joinGroupOnce {
    [self tapOnce:^BOOL(NSString *l) { return IsJoinGroupLabel(l); }
        notFound:@"Không thấy nút Tham gia trên màn hình" done:@"Đã bấm tham gia"
          dayKey:@"fbq.gday" countKey:@"fbq.groups" limit:[Defs() integerForKey:@"fbq.glimit"]];
}

- (void)tapOnce:(BOOL (^)(NSString *))matcher notFound:(NSString *)notFound done:(NSString *)done
         dayKey:(NSString *)dayKey countKey:(NSString *)countKey limit:(NSInteger)limit {
    if (CountToday(dayKey, countKey) >= limit) {
        [self toast:[NSString stringWithFormat:@"Đủ %ld lượt hôm nay", (long)limit]]; return;
    }
    UIWindow *win = HostWindow(); if (!win) return;
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);

    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(100, 0, 60, 0));
    UIView *best = nil; CGFloat bestY = CGFLOAT_MAX;
    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!(v.isAccessibilityElement || [v isKindOfClass:UIControl.class])) continue;
        if (!matcher(v.accessibilityLabel)) continue;
        CGRect r = [v convertRect:v.bounds toView:win];
        CGPoint c = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
        if (!CGRectContainsPoint(zone, c)) continue;
        if (c.y < bestY) { bestY = c.y; best = v; }
    }
    if (!best) { [self toast:notFound]; return; }

    NSString *before = best.accessibilityLabel ?: @"";
    BOOL ok = [best accessibilityActivate];
    if (!ok && [best isKindOfClass:UIControl.class])
        [(UIControl *)best sendActionsForControlEvents:UIControlEventTouchUpInside];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        BOOL changed = best.window == nil || best.hidden ||
                       ![before isEqualToString:best.accessibilityLabel ?: @""];
        if (changed) {
            NSInteger n = CountToday(dayKey, countKey) + 1;
            [Defs() setInteger:n forKey:countKey];
            [self toast:[NSString stringWithFormat:@"%@ ✓ (%ld/%ld)", done, (long)n, (long)limit]];
        } else {
            [self toast:@"Đã bấm nhưng chưa đổi trạng thái"];
        }
        NSLog(@"[FBQ] tapOnce activate=%d changed=%d label=%@", ok, changed, before);
    });
}

#pragma mark Like

- (void)tryLike {
    UIWindow *win = HostWindow(); if (!win) return;
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);

    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(110, 0, 90, 0));
    UIView *best = nil; CGFloat bestDist = CGFLOAT_MAX;
    for (UIView *v in all) {
        if (v == self.button) continue;
        if (!(v.isAccessibilityElement || v.accessibilityIdentifier.length)) continue;
        if (!IsLikeCandidate(v.accessibilityIdentifier, v.accessibilityLabel, v.accessibilityTraits)) continue;
        CGRect r = [v convertRect:v.bounds toView:win];
        CGPoint c = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
        if (!CGRectContainsPoint(zone, c)) continue;
        CGFloat dist = fabs(c.y - CGRectGetMidY(win.bounds));
        if (dist < bestDist) { bestDist = dist; best = v; }
    }
    if (!best) { [self toast:@"Không thấy nút Thích"]; return; }

    NSString *before = best.accessibilityLabel ?: @"";
    BOOL ok = [best accessibilityActivate];
    if (!ok && [best isKindOfClass:UIControl.class])
        [(UIControl *)best sendActionsForControlEvents:UIControlEventTouchUpInside];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        BOOL changed = ![before isEqualToString:best.accessibilityLabel ?: @""] ||
                       ((best.accessibilityTraits & UIAccessibilityTraitSelected) != 0);
        if (changed) {
            BumpLikes();
            [self toast:[NSString stringWithFormat:@"Đã Like ✓ (%ld/%ld)", (long)LikesToday(), (long)CfgLimit()]];
        } else {
            [self toast:@"Đã bấm nhưng chưa đổi trạng thái"];
        }
        NSLog(@"[FBQ] like activate=%d changed=%d label=%@", ok, changed, before);
    });
}

@end

#pragma mark - Entry

__attribute__((constructor)) static void FBQInit(void) {
    __block id obs = [NSNotificationCenter.defaultCenter
        addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            [NSNotificationCenter.defaultCenter removeObserver:obs];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [[FBQController shared] install];
            });
        }];
}
