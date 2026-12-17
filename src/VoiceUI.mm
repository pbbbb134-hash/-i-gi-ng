#import <UIKit/UIKit.h>
#include "VoiceUI.h"
#include "VoiceDSP.h"

// ViewController trong suốt giúp bong bóng tự xoay đúng theo màn hình ngang/dọc của game
@interface VoiceBubbleRootVC : UIViewController
@end

@implementation VoiceBubbleRootVC
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)prefersStatusBarHidden { return YES; }
@end

// UIWindow pass-through: chỉ nhận cảm ứng khi chạm đúng vào bong bóng, thanh nhanh hoặc bảng chỉnh
@interface VoiceBubbleWindow : UIWindow
@property (nonatomic, weak) UIView *bubbleView;
@property (nonatomic, weak) UIView *quickBarView;
@property (nonatomic, weak) UIView *panelBackdropView;
@end

@implementation VoiceBubbleWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;

    // Nếu bảng chỉnh chi tiết đang mở thì nhận toàn bộ chạm trong backdrop
    if (self.panelBackdropView && !self.panelBackdropView.hidden) {
        if (hit == self.panelBackdropView || [hit isDescendantOfView:self.panelBackdropView]) {
            return hit;
        }
    }
    // Chạm đúng vào bong bóng
    if (self.bubbleView && !self.bubbleView.hidden &&
        (hit == self.bubbleView || [hit isDescendantOfView:self.bubbleView])) {
        return hit;
    }
    // Chạm đúng vào thanh chọn giọng nhanh
    if (self.quickBarView && !self.quickBarView.hidden &&
        (hit == self.quickBarView || [hit isDescendantOfView:self.quickBarView])) {
        return hit;
    }
    // Còn lại cho xuyên chạm 100% xuống game/app
    return nil;
}

@end

@interface VoiceChangerOverlay : NSObject

@property (nonatomic, strong) VoiceBubbleWindow *overlayWindow;
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, strong) UILabel *bubbleTagLabel;

@property (nonatomic, strong) UIView *quickBar;
@property (nonatomic, strong) NSMutableArray<UIButton *> *quickButtons;
@property (nonatomic, assign) BOOL quickBarExpanded;

@property (nonatomic, strong) UIView *panelBackdrop;
@property (nonatomic, strong) UIView *panelCard;
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSMutableArray<UIButton *> *presetButtons;

@property (nonatomic, strong) UISlider *pitchSlider;
@property (nonatomic, strong) UILabel *pitchValueLabel;
@property (nonatomic, strong) UISlider *brightSlider;
@property (nonatomic, strong) UILabel *brightValueLabel;
@property (nonatomic, strong) UISlider *lowCutSlider;
@property (nonatomic, strong) UILabel *lowCutValueLabel;

@property (nonatomic, strong) NSTimer *statusTimer;
@property (nonatomic, strong) NSTimer *dimTimer;
@property (nonatomic, assign) uint64_t lastCallbackCount;
@property (nonatomic, assign) BOOL tripleTapInstalled;

+ (instancetype)shared;
- (void)attachIfNeeded;

@end

@implementation VoiceChangerOverlay

+ (instancetype)shared {
    static VoiceChangerOverlay *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[VoiceChangerOverlay alloc] init];
    });
    return instance;
}

- (UIWindowScene *)activeWindowScene API_AVAILABLE(ios(13.0)) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive &&
            [scene isKindOfClass:[UIWindowScene class]]) {
            return (UIWindowScene *)scene;
        }
    }
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

- (UIWindow *)hostKeyWindow {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *ws = [self activeWindowScene];
        for (UIWindow *w in ws.windows) {
            if (w != self.overlayWindow && w.isKeyWindow && !w.hidden) return w;
        }
        for (UIWindow *w in ws.windows) {
            if (w != self.overlayWindow && !w.hidden) return w;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w != self.overlayWindow && !w.hidden) return w;
    }
#pragma clang diagnostic pop
    return nil;
}

- (void)attachIfNeeded {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlayWindow) {
            VoiceBubbleWindow *win = nil;
            if (@available(iOS 13.0, *)) {
                UIWindowScene *ws = [self activeWindowScene];
                if (ws) {
                    win = [[VoiceBubbleWindow alloc] initWithWindowScene:ws];
                }
            }
            if (!win) {
                win = [[VoiceBubbleWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
            }
            win.windowLevel = UIWindowLevelAlert + 50;
            win.backgroundColor = [UIColor clearColor];
            win.rootViewController = [[VoiceBubbleRootVC alloc] init];
            win.rootViewController.view.backgroundColor = [UIColor clearColor];
            win.hidden = NO;
            self.overlayWindow = win;

            [self buildFloatingBubbleInView:win.rootViewController.view];
        } else {
            self.overlayWindow.hidden = NO;
        }

        // Gắn cử chỉ chạm 3 ngón tay lên window chính của app để hiện lại bong bóng nếu đã ẩn
        if (!self.tripleTapInstalled) {
            UIWindow *host = [self hostKeyWindow];
            if (host) {
                UITapGestureRecognizer *tripleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleThreeFingerTap:)];
                tripleTap.numberOfTouchesRequired = 3;
                tripleTap.numberOfTapsRequired = 1;
                tripleTap.cancelsTouchesInView = NO;
                [host addGestureRecognizer:tripleTap];
                self.tripleTapInstalled = YES;
            }
        }

        [self refreshBubbleAppearance];
    });
}

- (void)buildFloatingBubbleInView:(UIView *)root {
    CGFloat size = 48.0;
    CGFloat startX = MAX(12.0, root.bounds.size.width - size - 12.0);
    CGFloat startY = MAX(60.0, root.bounds.size.height * 0.28);

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(startX, startY, size, size);
    btn.layer.cornerRadius = size * 0.5;
    btn.layer.borderWidth = 2.0;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.45;
    btn.layer.shadowRadius = 6.0;
    btn.layer.shadowOffset = CGSizeMake(0, 2);

    UILabel *iconLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 4, size, 24)];
    iconLbl.text = @"🎤";
    iconLbl.textAlignment = NSTextAlignmentCenter;
    iconLbl.font = [UIFont systemFontOfSize:19.0];
    iconLbl.userInteractionEnabled = NO;
    [btn addSubview:iconLbl];

    UILabel *tagLbl = [[UILabel alloc] initWithFrame:CGRectMake(2, 28, size - 4, 14)];
    tagLbl.text = @"OFF";
    tagLbl.textAlignment = NSTextAlignmentCenter;
    tagLbl.textColor = [UIColor whiteColor];
    tagLbl.font = [UIFont boldSystemFontOfSize:8.5];
    tagLbl.userInteractionEnabled = NO;
    [btn addSubview:tagLbl];
    self.bubbleTagLabel = tagLbl;

    [btn addTarget:self action:@selector(onBubbleTap) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [btn addGestureRecognizer:pan];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    lp.minimumPressDuration = 0.45;
    [btn addGestureRecognizer:lp];

    [root addSubview:btn];
    self.floatingButton = btn;
    self.overlayWindow.bubbleView = btn;

    [self scheduleDimBubble];
}

- (NSString *)shortTagForCurrentPreset {
    if (!VoiceDSP_IsEnabled()) return @"OFF";
    switch (VoiceDSP_GetPreset()) {
        case VoicePresetGentle: return @"DỊU";
        case VoicePresetSweet:  return @"NGỌT";
        case VoicePresetLoli:   return @"LOLI";
        case VoicePresetMature: return @"CHỊ";
        case VoicePresetAnime:  return @"ANIME";
        case VoicePresetCute:   return @"CUTE";
        case VoicePresetCustom: return @"PRO";
        default: return @"OFF";
    }
}

- (void)refreshBubbleAppearance {
    if (!self.floatingButton) return;
    BOOL enabled = VoiceDSP_IsEnabled();
    self.bubbleTagLabel.text = [self shortTagForCurrentPreset];
    if (enabled) {
        self.floatingButton.backgroundColor = [UIColor colorWithRed:0.92 green:0.24 blue:0.56 alpha:0.94];
        self.floatingButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.88 alpha:1.0].CGColor;
    } else {
        self.floatingButton.backgroundColor = [UIColor colorWithRed:0.13 green:0.14 blue:0.19 alpha:0.86];
        self.floatingButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    }
    self.floatingButton.alpha = 0.96;
    [self refreshQuickBarSelection];
    [self scheduleDimBubble];
}

- (void)scheduleDimBubble {
    [self.dimTimer invalidate];
    if (self.quickBarExpanded || self.panelBackdrop) return;
    self.dimTimer = [NSTimer scheduledTimerWithTimeInterval:3.2
                                                     target:self
                                                   selector:@selector(dimBubble)
                                                   userInfo:nil
                                                    repeats:NO];
}

- (void)dimBubble {
    if (self.quickBarExpanded || self.panelBackdrop) return;
    [UIView animateWithDuration:0.35 animations:^{
        self.floatingButton.alpha = VoiceDSP_IsEnabled() ? 0.65 : 0.45;
    }];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *btn = pan.view;
    UIView *parent = btn.superview;
    if (!parent) return;

    if (pan.state == UIGestureRecognizerStateBegan) {
        [self.dimTimer invalidate];
        btn.alpha = 0.96;
        if (self.quickBarExpanded) {
            [self hideQuickBar];
        }
    }

    CGPoint translation = [pan translationInView:parent];
    CGPoint center = CGPointMake(btn.center.x + translation.x, btn.center.y + translation.y);
    [pan setTranslation:CGPointZero inView:parent];

    CGFloat halfW = btn.bounds.size.width * 0.5;
    CGFloat halfH = btn.bounds.size.height * 0.5;
    center.x = MAX(halfW + 8.0, MIN(parent.bounds.size.width - halfW - 8.0, center.x));
    center.y = MAX(halfH + 16.0, MIN(parent.bounds.size.height - halfH - 16.0, center.y));
    btn.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat snapX = (center.x < parent.bounds.size.width * 0.5)
            ? (halfW + 10.0)
            : (parent.bounds.size.width - halfW - 10.0);
        [UIView animateWithDuration:0.22 animations:^{
            btn.center = CGPointMake(snapX, center.y);
        }];
        [self scheduleDimBubble];
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state == UIGestureRecognizerStateBegan) {
        [self hideQuickBar];
        [self openPanel];
    }
}

- (void)handleThreeFingerTap:(UITapGestureRecognizer *)tap {
    if (self.floatingButton) {
        self.floatingButton.hidden = NO;
        [self refreshBubbleAppearance];
    }
}

#pragma mark - Thanh bong bóng chọn giọng nhanh

- (void)onBubbleTap {
    if (self.panelBackdrop) {
        [self closePanel];
        return;
    }
    if (self.quickBarExpanded) {
        [self hideQuickBar];
    } else {
        [self showQuickBar];
    }
}

- (void)showQuickBar {
    UIView *root = self.overlayWindow.rootViewController.view;
    if (!root || !self.floatingButton) return;

    [self.dimTimer invalidate];
    self.floatingButton.alpha = 0.98;

    if (self.quickBar) {
        [self.quickBar removeFromSuperview];
        self.quickBar = nil;
    }

    // Các nút trên thanh chọn nhanh: Tắt, Dịu, Ngọt, Loli, Chị, Anime, Cute, ⚙
    struct QuickItem {
        NSInteger tag; // >= 0: VoicePreset, -1: mở bảng tinh chỉnh
        const char *label;
    };
    const struct QuickItem items[] = {
        { VoicePresetOff,    "Tắt" },
        { VoicePresetGentle, "Dịu" },
        { VoicePresetSweet,  "Ngọt" },
        { VoicePresetLoli,   "Loli" },
        { VoicePresetMature, "Chị" },
        { VoicePresetAnime,  "Anime" },
        { VoicePresetCute,   "Cute" },
        { -1,                "⚙" }
    };
    int count = (int)(sizeof(items) / sizeof(items[0]));

    CGFloat barH = 40.0;
    CGFloat maxBarW = root.bounds.size.width - self.floatingButton.bounds.size.width - 34.0;
    CGFloat contentW = 8.0;
    CGFloat btnGap = 5.0;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scroll.showsHorizontalScrollIndicator = NO;

    self.quickButtons = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        NSString *title = [NSString stringWithUTF8String:items[i].label];
        CGFloat bw = (items[i].tag == -1) ? 34.0 : MAX(42.0, title.length * 9.5 + 14.0);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(contentW, 5.0, bw, barH - 10.0);
        b.tag = items[i].tag;
        b.layer.cornerRadius = 15.0;
        b.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(onQuickButtonTap:) forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:b];
        [self.quickButtons addObject:b];
        contentW += bw + btnGap;
    }
    contentW += 3.0;

    CGFloat barW = MIN(contentW, MAX(140.0, maxBarW));
    BOOL bubbleOnRight = (self.floatingButton.center.x > root.bounds.size.width * 0.5);
    CGFloat barX = bubbleOnRight
        ? (CGRectGetMinX(self.floatingButton.frame) - barW - 8.0)
        : (CGRectGetMaxX(self.floatingButton.frame) + 8.0);
    barX = MAX(8.0, MIN(root.bounds.size.width - barW - 8.0, barX));

    CGFloat barY = self.floatingButton.center.y - barH * 0.5;
    barY = MAX(16.0, MIN(root.bounds.size.height - barH - 16.0, barY));

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(barX, barY, barW, barH)];
    bar.backgroundColor = [UIColor colorWithRed:0.10 green:0.11 blue:0.16 alpha:0.94];
    bar.layer.cornerRadius = barH * 0.5;
    bar.layer.borderWidth = 1.2;
    bar.layer.borderColor = [UIColor colorWithRed:0.95 green:0.40 blue:0.68 alpha:0.55].CGColor;
    bar.clipsToBounds = YES;
    bar.alpha = 0.0;
    bar.transform = CGAffineTransformMakeScale(0.92, 0.92);

    scroll.frame = bar.bounds;
    scroll.contentSize = CGSizeMake(contentW, barH);
    [bar addSubview:scroll];

    [root addSubview:bar];
    self.quickBar = bar;
    self.overlayWindow.quickBarView = bar;
    self.quickBarExpanded = YES;

    [self refreshQuickBarSelection];

    [UIView animateWithDuration:0.18 animations:^{
        bar.alpha = 1.0;
        bar.transform = CGAffineTransformIdentity;
    }];
}

- (void)hideQuickBar {
    if (!self.quickBar) {
        self.quickBarExpanded = NO;
        return;
    }
    UIView *bar = self.quickBar;
    self.quickBar = nil;
    self.overlayWindow.quickBarView = nil;
    self.quickBarExpanded = NO;

    [UIView animateWithDuration:0.14 animations:^{
        bar.alpha = 0.0;
    } completion:^(BOOL finished) {
        [bar removeFromSuperview];
    }];
    [self scheduleDimBubble];
}

- (void)refreshQuickBarSelection {
    if (!self.quickBar || self.quickButtons.count == 0) return;
    BOOL enabled = VoiceDSP_IsEnabled();
    VoicePreset current = VoiceDSP_GetPreset();

    for (UIButton *b in self.quickButtons) {
        if (b.tag == -1) {
            b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        } else if (b.tag == VoicePresetOff) {
            b.backgroundColor = (!enabled)
                ? [UIColor colorWithRed:0.45 green:0.47 blue:0.54 alpha:0.95]
                : [UIColor colorWithWhite:1.0 alpha:0.08];
        } else if (enabled && (VoicePreset)b.tag == current) {
            b.backgroundColor = [UIColor colorWithRed:0.92 green:0.24 blue:0.56 alpha:0.95];
        } else {
            b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        }
    }
}

- (void)onQuickButtonTap:(UIButton *)sender {
    if (sender.tag == -1) {
        [self hideQuickBar];
        [self openPanel];
        return;
    }
    VoiceDSP_SetPreset((VoicePreset)sender.tag);
    [self refreshBubbleAppearance];
}

#pragma mark - Bảng tinh chỉnh chi tiết

- (void)openPanel {
    UIView *root = self.overlayWindow.rootViewController.view;
    if (!root) return;

    [self.dimTimer invalidate];
    [self hideQuickBar];

    if (self.panelBackdrop) {
        [self closePanel];
        return;
    }

    UIView *backdrop = [[UIView alloc] initWithFrame:root.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];

    UITapGestureRecognizer *bgTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleBackdropTap:)];
    bgTap.cancelsTouchesInView = NO;
    [backdrop addGestureRecognizer:bgTap];

    CGFloat cardW = MIN(340.0, root.bounds.size.width - 28.0);
    CGFloat cardH = MIN(455.0, root.bounds.size.height - 32.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(
        (root.bounds.size.width - cardW) * 0.5,
        (root.bounds.size.height - cardH) * 0.5,
        cardW,
        cardH
    )];
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    card.backgroundColor = [UIColor colorWithRed:0.10 green:0.11 blue:0.16 alpha:0.97];
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithRed:0.95 green:0.40 blue:0.68 alpha:0.50].CGColor;
    card.clipsToBounds = YES;

    [backdrop addSubview:card];
    [root addSubview:backdrop];

    self.panelBackdrop = backdrop;
    self.panelCard = card;
    self.overlayWindow.panelBackdropView = backdrop;

    [self populateCard:card];
    [self syncUIWithDSP];
    [self startStatusTimer];
}

- (void)handleBackdropTap:(UITapGestureRecognizer *)tap {
    CGPoint pt = [tap locationInView:self.panelBackdrop];
    if (!CGRectContainsPoint(self.panelCard.frame, pt)) {
        [self closePanel];
    }
}

- (void)closePanel {
    [self.statusTimer invalidate];
    self.statusTimer = nil;
    [self.panelBackdrop removeFromSuperview];
    self.panelBackdrop = nil;
    self.panelCard = nil;
    self.overlayWindow.panelBackdropView = nil;
    [self refreshBubbleAppearance];
}

- (void)hideFloatingButton {
    [self closePanel];
    [self hideQuickBar];
    if (self.floatingButton) {
        self.floatingButton.hidden = YES;
    }
}

- (void)populateCard:(UIView *)card {
    CGFloat w = card.bounds.size.width;
    CGFloat pad = 14.0;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 54)];
    header.backgroundColor = [UIColor colorWithRed:0.15 green:0.13 blue:0.22 alpha:1.0];
    [card addSubview:header];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, 8, w - 130, 22)];
    title.text = @"🎤 Fake Giọng Nữ";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16.0];
    [header addSubview:title];

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(pad, 30, w - 130, 16)];
    status.text = @"Đang chờ bật micro...";
    status.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    status.font = [UIFont systemFontOfSize:11.0];
    [header addSubview:status];
    self.statusLabel = status;

    UISwitch *sw = [[UISwitch alloc] init];
    sw.onTintColor = [UIColor colorWithRed:0.93 green:0.28 blue:0.58 alpha:1.0];
    sw.transform = CGAffineTransformMakeScale(0.85, 0.85);
    sw.center = CGPointMake(w - 72, 27);
    [sw addTarget:self action:@selector(toggleEnable:) forControlEvents:UIControlEventValueChanged];
    [header addSubview:sw];
    self.enableSwitch = sw;

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(w - 38, 12, 28, 28);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor colorWithWhite:0.85 alpha:1.0] forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
    [closeBtn addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:closeBtn];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 54, w, card.bounds.size.height - 54)];
    scroll.showsVerticalScrollIndicator = YES;
    [card addSubview:scroll];

    CGFloat y = 12.0;

    UILabel *sec1 = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, w - pad * 2, 18)];
    sec1.text = @"CHỌN KIỂU GIỌNG NỮ";
    sec1.textColor = [UIColor colorWithRed:0.98 green:0.58 blue:0.78 alpha:1.0];
    sec1.font = [UIFont boldSystemFontOfSize:11.5];
    [scroll addSubview:sec1];
    y += 24.0;

    self.presetButtons = [NSMutableArray array];
    CGFloat gap = 8.0;
    CGFloat btnW = (w - pad * 2 - gap) * 0.5;
    CGFloat btnH = 44.0;

    VoicePreset displayOrder[] = {
        VoicePresetGentle, VoicePresetSweet,
        VoicePresetLoli,   VoicePresetMature,
        VoicePresetAnime,  VoicePresetCute
    };
    for (int i = 0; i < 6; i++) {
        VoicePreset p = displayOrder[i];
        const VoicePresetInfo *info = VoiceDSP_GetPresetInfo((size_t)p);
        int col = i % 2;
        int row = i / 2;
        CGRect f = CGRectMake(pad + col * (btnW + gap), y + row * (btnH + gap), btnW, btnH);

        UIButton *pBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        pBtn.frame = f;
        pBtn.tag = (NSInteger)p;
        pBtn.layer.cornerRadius = 10.0;
        pBtn.layer.borderWidth = 1.0;
        pBtn.titleLabel.numberOfLines = 2;
        pBtn.titleLabel.textAlignment = NSTextAlignmentCenter;

        NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
        [attr appendAttributedString:[[NSAttributedString alloc]
            initWithString:[NSString stringWithFormat:@"%s\n", info->name]
                attributes:@{
                    NSFontAttributeName: [UIFont boldSystemFontOfSize:12.5],
                    NSForegroundColorAttributeName: [UIColor whiteColor]
                }]];
        [attr appendAttributedString:[[NSAttributedString alloc]
            initWithString:[NSString stringWithUTF8String:info->subtitle]
                attributes:@{
                    NSFontAttributeName: [UIFont systemFontOfSize:10.0],
                    NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0]
                }]];
        [pBtn setAttributedTitle:attr forState:UIControlStateNormal];
        [pBtn addTarget:self action:@selector(selectPreset:) forControlEvents:UIControlEventTouchUpInside];

        [scroll addSubview:pBtn];
        [self.presetButtons addObject:pBtn];
    }
    y += 3 * (btnH + gap) + 8.0;

    UILabel *sec2 = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, w - pad * 2, 18)];
    sec2.text = @"TINH CHỈNH CHI TIẾT (HỢP GIỌNG RIÊNG)";
    sec2.textColor = [UIColor colorWithRed:0.98 green:0.58 blue:0.78 alpha:1.0];
    sec2.font = [UIFont boldSystemFontOfSize:11.5];
    [scroll addSubview:sec2];
    y += 22.0;

    y = [self addSliderRowTo:scroll y:y width:w pad:pad title:@"Cao độ (Pitch)"   min:-4.0f  max:12.0f  action:@selector(pitchChanged:)  outSlider:&_pitchSlider  outLabel:&_pitchValueLabel];
    y = [self addSliderRowTo:scroll y:y width:w pad:pad title:@"Độ trong / Sáng"  min:0.0f   max:6.0f   action:@selector(brightChanged:) outSlider:&_brightSlider outLabel:&_brightValueLabel];
    y = [self addSliderRowTo:scroll y:y width:w pad:pad title:@"Lọc giọng trầm"   min:80.0f  max:320.0f action:@selector(lowCutChanged:) outSlider:&_lowCutSlider outLabel:&_lowCutValueLabel];

    y += 6.0;

    UIButton *hideBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    hideBtn.frame = CGRectMake(pad, y, w - pad * 2, 34);
    hideBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    hideBtn.layer.cornerRadius = 9.0;
    [hideBtn setTitle:@"Ẩn bong bóng 🎤 (Chạm 3 ngón tay để hiện lại)" forState:UIControlStateNormal];
    [hideBtn setTitleColor:[UIColor colorWithWhite:0.82 alpha:1.0] forState:UIControlStateNormal];
    hideBtn.titleLabel.font = [UIFont systemFontOfSize:11.5];
    [hideBtn addTarget:self action:@selector(hideFloatingButton) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:hideBtn];
    y += 46.0;

    scroll.contentSize = CGSizeMake(w, y);
}

- (CGFloat)addSliderRowTo:(UIScrollView *)parent
                        y:(CGFloat)y
                    width:(CGFloat)w
                      pad:(CGFloat)pad
                    title:(NSString *)title
                      min:(float)minVal
                      max:(float)maxVal
                   action:(SEL)action
                outSlider:(UISlider * __strong *)outSlider
                 outLabel:(UILabel * __strong *)outLabel {
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, w - pad * 2 - 75, 18)];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:12.5];
    [parent addSubview:lbl];

    UILabel *valLbl = [[UILabel alloc] initWithFrame:CGRectMake(w - pad - 75, y, 75, 18)];
    valLbl.textAlignment = NSTextAlignmentRight;
    valLbl.textColor = [UIColor colorWithRed:1.0 green:0.72 blue:0.86 alpha:1.0];
    valLbl.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
    [parent addSubview:valLbl];

    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(pad, y + 18, w - pad * 2, 28)];
    slider.minimumValue = minVal;
    slider.maximumValue = maxVal;
    slider.minimumTrackTintColor = [UIColor colorWithRed:0.93 green:0.28 blue:0.58 alpha:1.0];
    slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.2];
    [slider addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [parent addSubview:slider];

    if (outSlider) *outSlider = slider;
    if (outLabel) *outLabel = valLbl;
    return y + 48.0;
}

- (void)syncUIWithDSP {
    BOOL enabled = VoiceDSP_IsEnabled();
    VoicePreset current = VoiceDSP_GetPreset();

    self.enableSwitch.on = enabled;

    for (UIButton *btn in self.presetButtons) {
        BOOL selected = enabled && ((VoicePreset)btn.tag == current);
        if (selected) {
            btn.backgroundColor = [UIColor colorWithRed:0.90 green:0.24 blue:0.54 alpha:0.88];
            btn.layer.borderColor = [UIColor colorWithRed:1.0 green:0.76 blue:0.88 alpha:1.0].CGColor;
        } else {
            btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
            btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        }
    }

    float pitch = VoiceDSP_GetPitchSemitones();
    float bright = VoiceDSP_GetBrightnessDb();
    float lowCut = VoiceDSP_GetLowCutHz();

    self.pitchSlider.value = pitch;
    self.pitchValueLabel.text = [NSString stringWithFormat:@"%+.1f st", pitch];

    self.brightSlider.value = bright;
    self.brightValueLabel.text = [NSString stringWithFormat:@"+%.1f dB", bright];

    self.lowCutSlider.value = lowCut;
    self.lowCutValueLabel.text = [NSString stringWithFormat:@"%.0f Hz", lowCut];

    [self refreshBubbleAppearance];
}

- (void)toggleEnable:(UISwitch *)sw {
    if (sw.isOn && VoiceDSP_GetPreset() == VoicePresetOff) {
        VoiceDSP_SetPreset(VoicePresetSweet);
    } else {
        VoiceDSP_SetEnabled(sw.isOn);
    }
    [self syncUIWithDSP];
}

- (void)selectPreset:(UIButton *)sender {
    VoiceDSP_SetPreset((VoicePreset)sender.tag);
    [self syncUIWithDSP];
}

- (void)pitchChanged:(UISlider *)slider {
    VoiceDSP_SetPitchSemitones(slider.value);
    [self syncUIWithDSP];
}

- (void)brightChanged:(UISlider *)slider {
    VoiceDSP_SetBrightnessDb(slider.value);
    [self syncUIWithDSP];
}

- (void)lowCutChanged:(UISlider *)slider {
    VoiceDSP_SetLowCutHz(slider.value);
    [self syncUIWithDSP];
}

- (void)startStatusTimer {
    self.lastCallbackCount = VoiceDSP_GetProcessedCallbacks();
    [self.statusTimer invalidate];
    self.statusTimer = [NSTimer scheduledTimerWithTimeInterval:0.6
                                                        target:self
                                                      selector:@selector(updateMicStatus)
                                                      userInfo:nil
                                                       repeats:YES];
    [self updateMicStatus];
}

- (void)updateMicStatus {
    uint64_t count = VoiceDSP_GetProcessedCallbacks();
    double sr = VoiceDSP_GetLastSampleRate();
    if (count > self.lastCallbackCount && sr > 0) {
        self.statusLabel.text = [NSString stringWithFormat:@"● Micro đang chạy (%.0f Hz)", sr];
        self.statusLabel.textColor = [UIColor colorWithRed:0.35 green:0.92 blue:0.55 alpha:1.0];
    } else if (sr > 0) {
        self.statusLabel.text = [NSString stringWithFormat:@"Micro sẵn sàng (%.0f Hz)", sr];
        self.statusLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    } else {
        self.statusLabel.text = @"Chờ bật mic trong game/app...";
        self.statusLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    }
    self.lastCallbackCount = count;
}

@end

void VoiceUI_Install(void) {
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[VoiceChangerOverlay shared] attachIfNeeded];
        });
    }];
}
