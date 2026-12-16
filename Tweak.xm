#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - Vietnamese name data

static NSArray<NSString *> *FBQNSurnames(void) {
    return @[@"Nguyễn", @"Trần", @"Lê", @"Phạm", @"Hoàng", @"Huỳnh", @"Phan", @"Vũ", @"Võ", @"Đặng",
             @"Bùi", @"Đỗ", @"Hồ", @"Ngô", @"Dương", @"Lý", @"Đào", @"Đinh", @"Trịnh", @"Mai",
             @"Cao", @"Tạ", @"Lâm", @"Châu", @"Tô", @"Chu", @"Quách", @"Hà", @"Tăng", @"Thái",
             @"Kiều", @"La", @"Lưu", @"Mạc", @"Triệu", @"Từ", @"Vương", @"Tôn", @"Phùng"];
}

static NSArray<NSString *> *FBQNMaleMiddles(void) {
    return @[@"Văn", @"Hữu", @"Đức", @"Quốc", @"Gia", @"Minh", @"Tuấn", @"Trọng", @"Đình", @"Công",
             @"Thành", @"Tấn", @"Đăng", @"Mạnh", @"Hải", @"Trung", @"Chí", @"Tường", @"Nhật", @"Thiên",
             @"Khánh", @"Phúc", @"Xuân"];
}

static NSArray<NSString *> *FBQNFemaleMiddles(void) {
    return @[@"Thị", @"Ngọc", @"Thanh", @"Kim", @"Mỹ", @"Diệu", @"Thùy", @"Phương", @"Quỳnh", @"Bảo",
             @"Gia", @"Khánh", @"Hoàng"];
}

static NSArray<NSString *> *FBQNMaleGivenNames(void) {
    return @[@"An", @"Bình", @"Bảo", @"Dũng", @"Duy", @"Đạt", @"Đức", @"Hải", @"Hiếu", @"Hoàng",
             @"Hùng", @"Huy", @"Khang", @"Khánh", @"Khoa", @"Kiên", @"Long", @"Minh", @"Nam", @"Phong",
             @"Phúc", @"Quân", @"Quang", @"Sơn", @"Thành", @"Thiện", @"Thịnh", @"Trí", @"Trung", @"Tuấn", @"Tú"];
}

static NSArray<NSString *> *FBQNFemaleGivenNames(void) {
    return @[@"An", @"Anh", @"Châu", @"Giang", @"Hà", @"Lan", @"Linh", @"My", @"Ngân", @"Ngọc",
             @"Nhi", @"Nhiên", @"Phương", @"Quỳnh", @"Tâm", @"Thảo", @"Thu", @"Trang", @"Vy", @"Yến"];
}

static NSString *FBQNRandom(NSArray<NSString *> *items) {
    if (items.count == 0) return @"";
    return items[arc4random_uniform((uint32_t)items.count)];
}

static NSString *FBQNNormalize(NSString *text) {
    NSString *trimmed = [(text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [trimmed stringByReplacingOccurrencesOfString:@"\\s+" withString:@" "
                                                 options:NSRegularExpressionSearch
                                                   range:NSMakeRange(0, trimmed.length)];
}

// Khai báo trước
static BOOL FBQNFillFacebookFields(NSString *family, NSString *given);
static void FBQNShowFillFailure(NSString *family, NSString *given);
static void FBQNAutoContinue(void);

static BOOL FBQNChainedBirthDateFlow = NO;
static NSString * const FBQNButtonIdentifier = @"com.contrung556.fbquickname.floating";

@class FBQNPanelController;

@interface FBQNStepOneViewController : UIViewController
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic, copy) NSString *familyName;
@property (nonatomic, copy) NSString *givenName;
@end

@interface FBQNPanelController : UIViewController
@property (nonatomic, strong) UITextField *familyField;
@property (nonatomic, strong) UITextField *givenField;
@property (nonatomic, strong) NSLayoutConstraint *cardCenterY;
@end

#pragma mark - Step 1

@implementation FBQNStepOneViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *heading = [[UILabel alloc] init];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.text = @"Bước 1";
    heading.font = [UIFont boldSystemFontOfSize:25.0];
    heading.textColor = [UIColor labelColor];
    [self.view addSubview:heading];

    UILabel *caption = [[UILabel alloc] init];
    caption.translatesAutoresizingMaskIntoConstraints = NO;
    caption.text = @"Họ tên đã nhập";
    caption.font = [UIFont systemFontOfSize:15.0];
    caption.textColor = [UIColor secondaryLabelColor];
    [self.view addSubview:caption];

    UILabel *nameLabel = [[UILabel alloc] init];
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    nameLabel.text = self.fullName ?: @"";
    nameLabel.numberOfLines = 0;
    nameLabel.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
    nameLabel.textColor = [UIColor labelColor];
    [self.view addSubview:nameLabel];

    UIButton *fill = [UIButton buttonWithType:UIButtonTypeSystem];
    fill.translatesAutoresizingMaskIntoConstraints = NO;
    fill.backgroundColor = [UIColor systemGreenColor];
    fill.layer.cornerRadius = 11.0;
    fill.clipsToBounds = YES;
    [fill setTitle:@"ĐIỀN VÀO FACEBOOK" forState:UIControlStateNormal];
    [fill setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    fill.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    [fill addTarget:self action:@selector(fillIntoFacebook) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:fill];

    UIButton *back = [UIButton buttonWithType:UIButtonTypeSystem];
    back.translatesAutoresizingMaskIntoConstraints = NO;
    [back setTitle:@"QUAY LẠI" forState:UIControlStateNormal];
    back.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    [back addTarget:self action:@selector(closeStep) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:back];

    [NSLayoutConstraint activateConstraints:@[
        [heading.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:30.0],
        [heading.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:24.0],
        [caption.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:28.0],
        [caption.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [nameLabel.topAnchor constraintEqualToAnchor:caption.bottomAnchor constant:10.0],
        [nameLabel.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [nameLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24.0],
        [fill.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:28.0],
        [fill.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [fill.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-24.0],
        [fill.heightAnchor constraintEqualToConstant:46.0],
        [back.topAnchor constraintEqualToAnchor:fill.bottomAnchor constant:14.0],
        [back.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor]
    ]];
}

- (void)closeStep {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)fillIntoFacebook {
    NSString *family = self.familyName ?: @"";
    NSString *given = self.givenName ?: @"";
    FBQNChainedBirthDateFlow = YES;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{
        if (FBQNFillFacebookFields(family, given)) {
            FBQNAutoContinue();
        } else {
            FBQNChainedBirthDateFlow = NO;
            FBQNShowFillFailure(family, given);
        }
    }];
}

@end

#pragma mark - Name panel

@implementation FBQNPanelController

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder {
    UITextField *field = [[UITextField alloc] init];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.placeholder = placeholder;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.backgroundColor = [UIColor secondarySystemBackgroundColor];
    field.textColor = [UIColor labelColor];
    field.font = [UIFont systemFontOfSize:16.0];
    [field.heightAnchor constraintEqualToConstant:46.0].active = YES;
    return field;
}

- (UIButton *)buttonWithTitle:(NSString *)title color:(UIColor *)color action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = color;
    button.layer.cornerRadius = 11.0;
    button.clipsToBounds = YES;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintEqualToConstant:46.0].active = YES;
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.48];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hideKeyboard)];
    dismissTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:dismissTap];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 20.0;
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.shadowOpacity = 0.20;
    card.layer.shadowRadius = 18.0;
    card.layer.shadowOffset = CGSizeMake(0.0, 8.0);
    [self.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"FBQuickName";
    title.font = [UIFont boldSystemFontOfSize:22.0];
    title.textColor = [UIColor labelColor];
    [card addSubview:title];

    UILabel *subtitle = [[UILabel alloc] init];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.text = @"Nhập họ tên hoặc tạo tên ngẫu nhiên";
    subtitle.font = [UIFont systemFontOfSize:13.0];
    subtitle.textColor = [UIColor secondaryLabelColor];
    [card addSubview:subtitle];

    self.familyField = [self fieldWithPlaceholder:@"Họ và tên đệm"];
    self.givenField = [self fieldWithPlaceholder:@"Tên"];
    [card addSubview:self.familyField];
    [card addSubview:self.givenField];

    UIButton *random = [self buttonWithTitle:@"RANDOM TÊN" color:[UIColor systemIndigoColor] action:@selector(randomName)];
    UIButton *next = [self buttonWithTitle:@"TIẾP" color:[UIColor systemBlueColor] action:@selector(continueToStepOne)];
    [card addSubview:random];
    [card addSubview:next];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setTitle:@"ĐÓNG" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    self.cardCenterY = [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        self.cardCenterY,
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:22.0],
        [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-22.0],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:22.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:5.0],
        [subtitle.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [self.familyField.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:20.0],
        [self.familyField.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [self.familyField.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [self.givenField.topAnchor constraintEqualToAnchor:self.familyField.bottomAnchor constant:10.0],
        [self.givenField.leadingAnchor constraintEqualToAnchor:self.familyField.leadingAnchor],
        [self.givenField.trailingAnchor constraintEqualToAnchor:self.familyField.trailingAnchor],
        [random.topAnchor constraintEqualToAnchor:self.givenField.bottomAnchor constant:14.0],
        [random.leadingAnchor constraintEqualToAnchor:self.familyField.leadingAnchor],
        [random.trailingAnchor constraintEqualToAnchor:self.familyField.trailingAnchor],
        [next.topAnchor constraintEqualToAnchor:random.bottomAnchor constant:10.0],
        [next.leadingAnchor constraintEqualToAnchor:self.familyField.leadingAnchor],
        [next.trailingAnchor constraintEqualToAnchor:self.familyField.trailingAnchor],
        [close.topAnchor constraintEqualToAnchor:next.bottomAnchor constant:8.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12.0]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChange:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
}

- (void)hideKeyboard {
    [self.view endEditing:YES];
}

- (void)keyboardWillChange:(NSNotification *)note {
    CGRect kb = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat overlap = CGRectGetHeight(self.view.bounds) - [self.view convertRect:kb fromView:nil].origin.y;
    self.cardCenterY.constant = -MIN(MAX(overlap / 2.0, 0.0), 160.0);
    [UIView animateWithDuration:0.25 animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)keyboardWillHide:(NSNotification *)note {
    self.cardCenterY.constant = 0.0;
    [UIView animateWithDuration:0.25 animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)randomName {
    BOOL female = arc4random_uniform(2) == 0;
    NSString *middle = FBQNRandom(female ? FBQNFemaleMiddles() : FBQNMaleMiddles());
    NSString *given = FBQNRandom(female ? FBQNFemaleGivenNames() : FBQNMaleGivenNames());
    self.familyField.text = [NSString stringWithFormat:@"%@ %@", FBQNRandom(FBQNSurnames()), middle];
    self.givenField.text = given;
}

- (void)continueToStepOne {
    NSString *family = FBQNNormalize(self.familyField.text);
    NSString *given = FBQNNormalize(self.givenField.text);
    if (family.length == 0 || given.length == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Thiếu thông tin"
                                                                       message:@"Vui lòng nhập đầy đủ họ và tên trước khi tiếp tục."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"ĐÃ HIỂU" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    [self.view endEditing:YES];
    FBQNStepOneViewController *step = [[FBQNStepOneViewController alloc] init];
    step.familyName = family;
    step.givenName = given;
    step.fullName = [NSString stringWithFormat:@"%@ %@", family, given];
    [self.navigationController pushViewController:step animated:YES];
}

- (void)closePanel {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Window helpers

static UIViewController *FBQNTopController(UIViewController *controller) {
    if (!controller) return nil;
    if (controller.presentedViewController) return FBQNTopController(controller.presentedViewController);
    if ([controller isKindOfClass:UINavigationController.class]) {
        return FBQNTopController(((UINavigationController *)controller).visibleViewController);
    }
    if ([controller isKindOfClass:UITabBarController.class]) {
        return FBQNTopController(((UITabBarController *)controller).selectedViewController);
    }
    return controller;
}

static UIWindow *FBQNKeyWindow(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow) return window;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return app.keyWindow;
#pragma clang diagnostic pop
}

static NSArray<UIWindow *> *FBQNAllWindows(void) {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    UIApplication *app = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *win in ((UIWindowScene *)scene).windows) {
                if (!win.hidden && win.alpha > 0.01 && ![windows containsObject:win]) {
                    [windows addObject:win];
                }
            }
        }
    }
    UIWindow *key = FBQNKeyWindow();
    if (key && !key.hidden && key.alpha > 0.01 && ![windows containsObject:key]) {
        [windows addObject:key];
    }
    return windows;
}

#pragma mark - Auto fill

static NSString *FBQNFold(NSString *text) {
    if (text.length == 0) return @"";
    NSString *folded = [text stringByFoldingWithOptions:(NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch)
                                                 locale:[NSLocale localeWithLocaleIdentifier:@"en_US"]];
    return [folded stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static void FBQNCollectTextFields(UIView *view, NSMutableArray<UITextField *> *result) {
    if (!view || view.hidden || view.alpha < 0.01) return;
    if ([view isKindOfClass:UITextField.class]) [result addObject:(UITextField *)view];
    for (UIView *sub in view.subviews) FBQNCollectTextFields(sub, result);
}

static NSArray<NSString *> *FBQNFieldLabels(UITextField *field) {
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSArray *raw = @[field.placeholder ?: @"",
                     field.accessibilityLabel ?: @"",
                     field.accessibilityIdentifier ?: @"",
                     field.attributedPlaceholder.string ?: @""];
    for (NSString *item in raw) {
        NSString *folded = FBQNFold(item);
        if (folded.length > 0) [labels addObject:folded];
    }
    return labels;
}

static BOOL FBQNLabelsLookLikeFamily(NSArray<NSString *> *labels) {
    for (NSString *l in labels) {
        if ([l isEqualToString:@"ho"] ||
            [l containsString:@"surname"] || [l containsString:@"last name"] ||
            [l containsString:@"family name"] || [l containsString:@"last_name"] ||
            [l containsString:@"lastname"]) return YES;
    }
    return NO;
}

static BOOL FBQNLabelsLookLikeGiven(NSArray<NSString *> *labels) {
    for (NSString *l in labels) {
        if ([l isEqualToString:@"ten"] ||
            [l containsString:@"first name"] || [l containsString:@"given name"] ||
            [l containsString:@"first_name"] || [l containsString:@"firstname"]) return YES;
    }
    return NO;
}

static void FBQNSetText(UITextField *field, NSString *text) {
    [field becomeFirstResponder];
    field.text = @"";
    [field sendActionsForControlEvents:UIControlEventEditingChanged];
    [field insertText:text];
    [field sendActionsForControlEvents:UIControlEventEditingChanged];
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:field];
}

static BOOL FBQNFillFacebookFields(NSString *family, NSString *given) {
    UIWindow *window = FBQNKeyWindow();
    if (!window) return NO;

    NSMutableArray<UITextField *> *fields = [NSMutableArray array];
    FBQNCollectTextFields(window, fields);

    UITextField *familyField = nil;
    UITextField *givenField = nil;
    for (UITextField *field in fields) {
        NSArray<NSString *> *labels = FBQNFieldLabels(field);
        if (!familyField && FBQNLabelsLookLikeFamily(labels)) {
            familyField = field;
        } else if (!givenField && FBQNLabelsLookLikeGiven(labels)) {
            givenField = field;
        }
    }

    if (!familyField && !givenField) return NO;
    if (familyField) FBQNSetText(familyField, family);
    if (givenField) FBQNSetText(givenField, given);
    return YES;
}

static void FBQNShowFillFailure(NSString *family, NSString *given) {
    NSString *full = [NSString stringWithFormat:@"%@ %@", family, given];
    UIPasteboard.generalPasteboard.string = full;

    UIViewController *top = FBQNTopController(FBQNKeyWindow().rootViewController);
    if (!top) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Không tìm thấy ô nhập"
                                                                   message:@"Hãy mở màn hình nhập họ tên của Facebook rồi thử lại. Họ tên đã được sao chép vào clipboard để bạn dán thủ công."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"ĐÃ HIỂU" style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Auto continue & gesture helpers

static UIView *FBQNFindViewWithLabels(UIView *root, NSArray<NSString *> *labels) {
    if (!root || root.hidden || root.alpha < 0.01) return nil;
    if (![root isKindOfClass:UITextField.class]) {
        NSString *folded = FBQNFold(root.accessibilityLabel);
        if (folded.length > 0 && [labels containsObject:folded]) return root;
    }
    for (UIView *sub in root.subviews) {
        UIView *found = FBQNFindViewWithLabels(sub, labels);
        if (found) return found;
    }
    return nil;
}

static void FBQNEnumerateGestureTargets(UIGestureRecognizer *gesture, void (^block)(id target, SEL action)) {
    NSArray *targets = nil;
    @try { targets = [gesture valueForKey:@"targets"]; } @catch (__unused NSException *e) {}
    for (id wrapper in targets) {
        Ivar targetIvar = class_getInstanceVariable([wrapper class], "_target");
        Ivar actionIvar = class_getInstanceVariable([wrapper class], "_action");
        if (!targetIvar || !actionIvar) continue;
        id target = object_getIvar(wrapper, targetIvar);
        SEL action = *(SEL *)((uint8_t *)(__bridge void *)wrapper + ivar_getOffset(actionIvar));
        if (target && action) block(target, action);
    }
}

static BOOL FBQNGestureLooksLikeTap(UIGestureRecognizer *gesture) {
    if (!gesture.enabled) return NO;
    NSString *name = NSStringFromClass(gesture.class);
    for (NSString *bad in @[@"Pan", @"Pinch", @"Rotation", @"Swipe", @"Edge", @"Scroll", @"Zoom",
                            @"Drag", @"Drop", @"Hover", @"Interaction", @"Selection", @"Loupe"]) {
        if ([name containsString:bad]) return NO;
    }
    return YES;
}

typedef BOOL (^FBQNViewAction)(UIView *view);

static BOOL FBQNWalkTree(UIView *view, NSInteger depth, FBQNViewAction action) {
    if (action(view)) return YES;
    if (depth <= 0) return NO;
    for (UIView *sub in view.subviews) {
        if (FBQNWalkTree(sub, depth - 1, action)) return YES;
    }
    return NO;
}

static BOOL FBQNWalkTreeAndParents(UIView *button, FBQNViewAction action) {
    if (FBQNWalkTree(button, 4, action)) return YES;
    UIView *parent = button.superview;
    for (NSInteger i = 0; i < 3 && parent; i++, parent = parent.superview) {
        if (action(parent)) return YES;
    }
    return NO;
}

#pragma mark - Gesture driving

static char kFBQNForcedStateKey;

static Class FBQNForcedClassFor(Class original) {
    NSString *name = [@"FBQNForced_" stringByAppendingString:NSStringFromClass(original)];
    Class existing = NSClassFromString(name);
    if (existing) return existing;
    Class cls = objc_allocateClassPair(original, name.UTF8String, 0);
    if (!cls) return Nil;

    IMP stateIMP = imp_implementationWithBlock(^NSInteger(id me) {
        return [objc_getAssociatedObject(me, &kFBQNForcedStateKey) integerValue];
    });
    class_addMethod(cls, @selector(state), stateIMP, "q@:");

    IMP countIMP = imp_implementationWithBlock(^NSUInteger(__unused id me) { return 1; });
    class_addMethod(cls, @selector(numberOfTouches), countIMP, "Q@:");

    IMP locationIMP = imp_implementationWithBlock(^CGPoint(UIGestureRecognizer *me, UIView *target) {
        UIView *base = me.view;
        if (!base) return CGPointZero;
        CGPoint center = CGPointMake(CGRectGetMidX(base.bounds), CGRectGetMidY(base.bounds));
        return target ? [base convertPoint:center toView:target] : center;
    });
    class_addMethod(cls, @selector(locationInView:), locationIMP, "{CGPoint=dd}@:@");

    IMP touchLocationIMP = imp_implementationWithBlock(^CGPoint(UIGestureRecognizer *me, __unused NSUInteger index, UIView *target) {
        UIView *base = me.view;
        if (!base) return CGPointZero;
        CGPoint center = CGPointMake(CGRectGetMidX(base.bounds), CGRectGetMidY(base.bounds));
        return target ? [base convertPoint:center toView:target] : center;
    });
    class_addMethod(cls, @selector(locationOfTouch:inView:), touchLocationIMP, "{CGPoint=dd}@:Q@");

    objc_registerClassPair(cls);
    return cls;
}

static BOOL FBQNDriveGesture(UIGestureRecognizer *gesture, BOOL withBegan) {
    NSMutableArray<NSArray *> *pairs = [NSMutableArray array];
    FBQNEnumerateGestureTargets(gesture, ^(id target, SEL action) {
        [pairs addObject:@[target, NSStringFromSelector(action)]];
    });
    if (pairs.count == 0) return NO;

    Class original = object_getClass(gesture);
    Class forced = FBQNForcedClassFor(original);
    if (!forced) return NO;

    void (^fire)(NSInteger) = ^(NSInteger state) {
        objc_setAssociatedObject(gesture, &kFBQNForcedStateKey, @(state), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (NSArray *pair in pairs) {
            id target = pair[0];
            SEL action = NSSelectorFromString(pair[1]);
            if ([target respondsToSelector:action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, gesture);
            }
        }
    };

    object_setClass(gesture, forced);
    if (withBegan) {
        fire(UIGestureRecognizerStateBegan);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            fire(UIGestureRecognizerStateEnded);
            object_setClass(gesture, original);
            objc_setAssociatedObject(gesture, &kFBQNForcedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        });
    } else {
        fire(UIGestureRecognizerStateEnded);
        object_setClass(gesture, original);
        objc_setAssociatedObject(gesture, &kFBQNForcedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return YES;
}

static BOOL FBQNDriveViewGestures(UIView *view, BOOL withBegan) {
    for (UIGestureRecognizer *gesture in [view.gestureRecognizers copy]) {
        if (!FBQNGestureLooksLikeTap(gesture)) continue;
        NSString *name = NSStringFromClass(gesture.class);
        if (![name containsString:@"Tap"] && ![name containsString:@"Touch"]) continue;
        if (FBQNDriveGesture(gesture, withBegan)) return YES;
    }
    return NO;
}

#pragma mark - Direct wheel scrolling & birth date step

static NSDate *FBQNRandomBirthDate(void) {
    // Random năm sinh trong khoảng 1994 - 2005
    NSInteger year = 1994 + (NSInteger)arc4random_uniform(12);
    NSInteger month = 1 + (NSInteger)arc4random_uniform(12);

    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *ym = [[NSDateComponents alloc] init];
    ym.year = year;
    ym.month = month;
    ym.day = 1;
    NSDate *firstDay = [cal dateFromComponents:ym];
    NSRange range = [cal rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:firstDay];
    NSInteger day = 1 + (NSInteger)arc4random_uniform((uint32_t)range.length);

    NSDateComponents *comps = [[NSDateComponents alloc] init];
    comps.year = year;
    comps.month = month;
    comps.day = day;
    return [cal dateFromComponents:comps];
}

static UIView *FBQNFindBirthDateView(UIView *root) {
    if (!root || root.hidden || root.alpha < 0.01) return nil;
    NSString *folded = FBQNFold(root.accessibilityLabel);
    if (folded.length > 0 && ([folded containsString:@"ngay sinh"] || [folded containsString:@"tuoi"] ||
                              [folded containsString:@"birthday"] || [folded containsString:@"date of birth"])) {
        return root;
    }
    for (UIView *sub in root.subviews) {
        UIView *found = FBQNFindBirthDateView(sub);
        if (found) return found;
    }
    return nil;
}

static UITextField *FBQNFindBirthDateTextField(UIView *root) {
    if (!root || root.hidden || root.alpha < 0.01) return nil;
    if ([root isKindOfClass:UITextField.class]) {
        NSString *folded = FBQNFold(root.accessibilityLabel);
        if ([folded containsString:@"tuoi"] || [folded containsString:@"ngay sinh"] ||
            [folded containsString:@"birthday"] || [folded containsString:@"date of birth"]) {
            return (UITextField *)root;
        }
    }
    for (UIView *sub in root.subviews) {
        UITextField *found = FBQNFindBirthDateTextField(sub);
        if (found) return found;
    }
    return nil;
}

static BOOL FBQNTriggerViewTap(UIView *view) {
    if (!view || view.hidden || view.alpha < 0.01) return NO;

    if ([view isKindOfClass:UIControl.class]) {
        UIControl *ctrl = (UIControl *)view;
        if (ctrl.enabled) {
            [ctrl sendActionsForControlEvents:UIControlEventTouchDown];
            [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
        }
    }

    if ([view accessibilityActivate]) return YES;
    if (FBQNDriveViewGestures(view, YES)) return YES;
    if (FBQNDriveViewGestures(view, NO)) return YES;

    return NO;
}

static void FBQNCollectIntersectingViews(UIView *view, UIWindow *window, CGRect targetRect, NSMutableArray<UIView *> *out) {
    if (!view || view.hidden || view.alpha < 0.01 || !view.superview) return;
    if ([view.accessibilityIdentifier isEqualToString:FBQNButtonIdentifier]) return;

    CGRect rectInWin = [view.superview convertRect:view.frame toView:window];
    if (CGRectIntersectsRect(rectInWin, targetRect) &&
        CGRectGetWidth(rectInWin) >= 4.0 &&
        CGRectGetHeight(rectInWin) >= 4.0) {
        [out addObject:view];
    }

    for (UIView *sub in view.subviews) {
        FBQNCollectIntersectingViews(sub, window, targetRect, out);
    }
}

static BOOL FBQNOpenBirthDatePickerDeep(void) {
    CGRect dobRect = CGRectMake(16.0, 192.0, 343.0, 60.0);
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];

    for (UIWindow *win in FBQNAllWindows()) {
        UITextField *tf = FBQNFindBirthDateTextField(win);
        if (tf) {
            [candidates addObject:tf];
            if (tf.superview) [candidates addObject:tf.superview];
        }
        FBQNCollectIntersectingViews(win, win, dobRect, candidates);
    }

    for (NSInteger i = (NSInteger)candidates.count - 1; i >= 0; i--) {
        UIView *v = candidates[(NSUInteger)i];
        if (FBQNTriggerViewTap(v)) {
            return YES;
        }
    }
    return NO;
}

static UIPickerView *FBQNFindPickerViewInTree(UIView *root) {
    if (!root || root.hidden || root.alpha < 0.01) return nil;
    if ([root isKindOfClass:UIPickerView.class]) return (UIPickerView *)root;
    for (UIView *sub in root.subviews) {
        UIPickerView *found = FBQNFindPickerViewInTree(sub);
        if (found) return found;
    }
    return nil;
}

static UIPickerView *FBQNFindPickerViewAcrossWindows(void) {
    for (UIWindow *win in FBQNAllWindows()) {
        UIPickerView *found = FBQNFindPickerViewInTree(win);
        if (found) return found;
    }
    return nil;
}

static BOOL FBQNTrySelectStandardPickerDate(NSDate *date) {
    UIPickerView *picker = FBQNFindPickerViewAcrossWindows();
    if (!picker || picker.numberOfComponents < 3) return NO;

    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *comps = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                     fromDate:date];

    NSArray<NSNumber *> *targets = @[@(comps.day), @(comps.month), @(comps.year)];
    for (NSInteger comp = 0; comp < MIN(picker.numberOfComponents, 3); comp++) {
        NSInteger rows = [picker numberOfRowsInComponent:comp];
        NSInteger targetVal = targets[(NSUInteger)comp].integerValue;
        NSInteger bestRow = NSNotFound;

        for (NSInteger r = 0; r < rows; r++) {
            NSString *title = nil;
            if ([picker.delegate respondsToSelector:@selector(pickerView:titleForRow:forComponent:)]) {
                title = [picker.delegate pickerView:picker titleForRow:r forComponent:comp];
            }
            if (!title) {
                UIView *v = [picker viewForRow:r forComponent:comp];
                if ([v isKindOfClass:UILabel.class]) title = ((UILabel *)v).text;
            }
            NSInteger num = title.integerValue;
            if (num == targetVal || [title containsString:[NSString stringWithFormat:@"%ld", (long)targetVal]]) {
                bestRow = r;
                break;
            }
        }

        if (bestRow != NSNotFound) {
            [picker selectRow:bestRow inComponent:comp animated:YES];
            if ([picker.delegate respondsToSelector:@selector(pickerView:didSelectRow:inComponent:)]) {
                [picker.delegate pickerView:picker didSelectRow:bestRow inComponent:comp];
            }
        }
    }
    return YES;
}

static void FBQNCollectScrollViewsInRect(UIView *view, UIWindow *win, CGRect rect, NSMutableArray<UIScrollView *> *out) {
    if (!view || view.hidden || view.alpha < 0.01 || !view.superview) return;
    if ([view isKindOfClass:UIScrollView.class]) {
        CGRect f = [view.superview convertRect:view.frame toView:win];
        if (CGRectIntersectsRect(f, rect)) {
            [out addObject:(UIScrollView *)view];
        }
    }
    for (UIView *sub in view.subviews) {
        FBQNCollectScrollViewsInRect(sub, win, rect, out);
    }
}

static void FBQNDrivePanGesturesInRect(UIView *view, UIWindow *win, CGRect rect, CGPoint delta) {
    if (!view || view.hidden || view.alpha < 0.01 || !view.superview) return;
    CGRect f = [view.superview convertRect:view.frame toView:win];
    if (CGRectIntersectsRect(f, rect)) {
        for (UIGestureRecognizer *g in [view.gestureRecognizers copy]) {
            if ([g isKindOfClass:UIPanGestureRecognizer.class] && g.enabled) {
                NSMutableArray<NSArray *> *pairs = [NSMutableArray array];
                FBQNEnumerateGestureTargets(g, ^(id target, SEL action) {
                    [pairs addObject:@[target, NSStringFromSelector(action)]];
                });
                if (pairs.count > 0) {
                    Class original = object_getClass(g);
                    Class forced = FBQNForcedClassFor(original);
                    if (forced) {
                        objc_setAssociatedObject(g, &kFBQNForcedStateKey, @(UIGestureRecognizerStateChanged), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)g;
                        object_setClass(g, forced);
                        [pan setTranslation:delta inView:win];
                        for (NSArray *pair in pairs) {
                            id target = pair[0];
                            SEL action = NSSelectorFromString(pair[1]);
                            if ([target respondsToSelector:action]) {
                                ((void (*)(id, SEL, id))objc_msgSend)(target, action, g);
                            }
                        }
                        objc_setAssociatedObject(g, &kFBQNForcedStateKey, @(UIGestureRecognizerStateEnded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        for (NSArray *pair in pairs) {
                            id target = pair[0];
                            SEL action = NSSelectorFromString(pair[1]);
                            if ([target respondsToSelector:action]) {
                                ((void (*)(id, SEL, id))objc_msgSend)(target, action, g);
                            }
                        }
                        object_setClass(g, original);
                        objc_setAssociatedObject(g, &kFBQNForcedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
            }
        }
    }
    for (UIView *sub in view.subviews) {
        FBQNDrivePanGesturesInRect(sub, win, rect, delta);
    }
}

static void FBQNStepColumnScroll(CGFloat colX, CGFloat dyPerStep, NSInteger stepsLeft, void (^done)(void)) {
    if (stepsLeft <= 0) {
        if (done) done();
        return;
    }

    UIWindow *win = FBQNKeyWindow();
    CGRect colRect = CGRectMake(colX - 35.0, 440.0, 70.0, 220.0);
    NSMutableArray<UIScrollView *> *scrolls = [NSMutableArray array];
    for (UIWindow *w in FBQNAllWindows()) {
        FBQNCollectScrollViewsInRect(w, w, colRect, scrolls);
    }

    BOOL movedAny = NO;
    for (UIScrollView *sv in scrolls) {
        CGPoint nextOffset = CGPointMake(sv.contentOffset.x, sv.contentOffset.y - dyPerStep);
        [sv setContentOffset:nextOffset animated:YES];
        if ([sv.delegate respondsToSelector:@selector(scrollViewDidScroll:)]) {
            [sv.delegate scrollViewDidScroll:sv];
        }
        if ([sv.delegate respondsToSelector:@selector(scrollViewDidEndDragging:willDecelerate:)]) {
            [sv.delegate scrollViewDidEndDragging:sv willDecelerate:YES];
        }
        if ([sv.delegate respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) {
            [sv.delegate scrollViewDidEndDecelerating:sv];
        }
        movedAny = YES;
    }

    if (!movedAny && win) {
        for (UIWindow *w in FBQNAllWindows()) {
            FBQNDrivePanGesturesInRect(w, w, colRect, CGPointMake(0.0, dyPerStep));
        }
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        FBQNStepColumnScroll(colX, dyPerStep, stepsLeft - 1, done);
    });
}

static void FBQNSelectRandomBirthDateViaWheel(NSDate *targetDate, void (^completion)(void)) {
    if (FBQNTrySelectStandardPickerDate(targetDate)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (completion) completion();
        });
        return;
    }

    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *comps = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                     fromDate:targetDate];

    NSInteger yearDiff = MAX(21, MIN(32, 2026 - comps.year));
    NSInteger yearSteps = MAX(6, yearDiff / 2);
    NSInteger monthSteps = MAX(1, (NSInteger)labs(comps.month - 12) / 2);
    NSInteger daySteps = MAX(1, (NSInteger)labs(comps.day - 16) / 3);

    CGFloat monthDy = (comps.month < 12) ? 55.0 : -55.0;
    CGFloat dayDy = (comps.day < 16) ? 55.0 : -55.0;

    // 1. Cuộn cột Năm (x ≈ 285)
    FBQNStepColumnScroll(285.0, 95.0, yearSteps, ^{
        // 2. Cuộn cột Tháng (x ≈ 187)
        FBQNStepColumnScroll(187.0, monthDy, monthSteps, ^{
            // 3. Cuộn cột Ngày (x ≈ 90)
            FBQNStepColumnScroll(90.0, dayDy, daySteps, ^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (completion) completion();
                });
            });
        });
    });
}

static void FBQNRunBirthDateStepWithRetry(NSInteger retriesLeft) {
    UIView *dobView = FBQNFindBirthDateView(FBQNKeyWindow());
    if (!dobView) {
        if (retriesLeft > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                FBQNRunBirthDateStepWithRetry(retriesLeft - 1);
            });
        }
        return;
    }

    // 1. Quét sâu vùng [16,192 343x60] để bật bảng chọn ngày sinh
    FBQNOpenBirthDatePickerDeep();

    // 2. Chờ 0.9s cho picker mở hoàn tất rồi cuộn trực tiếp bánh xe
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSDate *randomDOB = FBQNRandomBirthDate();
        FBQNSelectRandomBirthDateViaWheel(randomDOB, ^{
            // 3. Tiếp tục bấm nút "Tiếp"
            FBQNAutoContinue();
        });
    });
}

#pragma mark - Diagnostics

static void FBQNDescribeView(UIView *view, NSInteger indent, NSInteger depth, NSMutableString *out) {
    NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)(indent * 2) withString:@" " startingAtIndex:0];
    CGRect f = view.frame;
    [out appendFormat:@"%@%@ [%.0f,%.0f %.0fx%.0f] ui=%d axEl=%d label=%@\n",
        pad, NSStringFromClass(view.class), f.origin.x, f.origin.y, f.size.width, f.size.height,
        view.userInteractionEnabled, view.isAccessibilityElement, view.accessibilityLabel ?: @""];

    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        [out appendFormat:@"%@  control enabled=%d touchUpTargets:", pad, control.enabled];
        for (id item in control.allTargets) {
            id target = (item == (id)NSNull.null) ? nil : item;
            for (NSString *name in [control actionsForTarget:target forControlEvent:UIControlEventTouchUpInside]) {
                [out appendFormat:@" %@.%@", NSStringFromClass([item class]), name];
            }
        }
        [out appendString:@"\n"];
    }
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        [out appendFormat:@"%@  gesture %@ enabled=%d state=%ld:", pad, NSStringFromClass(gesture.class),
            gesture.enabled, (long)gesture.state];
        FBQNEnumerateGestureTargets(gesture, ^(id target, SEL action) {
            [out appendFormat:@" %@.%@", NSStringFromClass([target class]), NSStringFromSelector(action)];
        });
        [out appendString:@"\n"];
    }
    if (depth <= 0) return;
    for (UIView *sub in view.subviews) FBQNDescribeView(sub, indent + 1, depth - 1, out);
}

static void FBQNListLabels(UIView *view, NSMutableString *out) {
    if (!view || view.hidden || out.length > 6000) return;
    if (view.accessibilityLabel.length > 0 && ![view isKindOfClass:UITextField.class]) {
        [out appendFormat:@"  %@ label=%@\n", NSStringFromClass(view.class), view.accessibilityLabel];
    }
    for (UIView *sub in view.subviews) FBQNListLabels(sub, out);
}

static NSString *FBQNDiagnostics(UIView *button) {
    NSMutableString *out = [NSMutableString stringWithString:@"FBQN diag\n"];
    if (!button) {
        [out appendString:@"Khong tim thay view nhan Tiep/Next. Cac view co nhan:\n"];
        FBQNListLabels(FBQNKeyWindow(), out);
        return out;
    }
    [out appendString:@"== nut Tiep + con ==\n"];
    FBQNDescribeView(button, 0, 4, out);
    [out appendString:@"== cac view cha ==\n"];
    UIView *parent = button.superview;
    for (NSInteger i = 0; i < 4 && parent; i++, parent = parent.superview) {
        FBQNDescribeView(parent, i + 1, 0, out);
    }
    return out;
}

static void FBQNReportNextFailure(UIView *button, NSString *log) {
    FBQNChainedBirthDateFlow = NO;
    UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"%@\n%@", log ?: @"", FBQNDiagnostics(button)];
    UIViewController *top = FBQNTopController(FBQNKeyWindow().rootViewController);
    if (!top) return;
    NSString *message = [NSString stringWithFormat:@"Không tự bấm được nút Tiếp, bạn bấm tay giúp nhé.\n\n%@\nThông tin chẩn đoán đã được sao chép vào clipboard, bạn dán gửi mình để mình chỉnh lại.", log ?: @""];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Đã điền xong"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"ĐÃ HIỂU" style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
}

static void FBQNRunAttempts(UIView *button, NSArray<NSString *> *names, NSArray<FBQNViewAction> *actions,
                            NSUInteger index, NSMutableString *log) {
    if (!button.window) {
        if (FBQNChainedBirthDateFlow) {
            FBQNChainedBirthDateFlow = NO;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                FBQNRunBirthDateStepWithRetry(10);
            });
        }
        return;
    }
    if (index >= actions.count) {
        FBQNReportNextFailure(button, log);
        return;
    }
    BOOL ran = actions[index](button);
    [log appendFormat:@"- %@: %@\n", names[index], ran ? @"đã chạy nhưng màn hình không đổi" : @"không áp dụng được"];
    double delay = ran ? 1.0 : 0.05;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        FBQNRunAttempts(button, names, actions, index + 1, log);
    });
}

static void FBQNAutoContinue(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [FBQNKeyWindow() endEditing:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *button = FBQNFindViewWithLabels(FBQNKeyWindow(), @[@"tiep", @"tiep tuc", @"next", @"continue"]);
            if (!button) {
                FBQNReportNextFailure(nil, @"- không tìm thấy view có nhãn Tiếp/Next\n");
                return;
            }
            NSArray<NSString *> *names = @[@"accessibilityActivate", @"gesture Began→Ended", @"gesture Ended"];
            NSArray<FBQNViewAction> *actions = @[
                ^BOOL(UIView *v) { return [v accessibilityActivate]; },
                ^BOOL(UIView *v) { return FBQNWalkTreeAndParents(v, ^BOOL(UIView *x) { return FBQNDriveViewGestures(x, YES); }); },
                ^BOOL(UIView *v) { return FBQNWalkTreeAndParents(v, ^BOOL(UIView *x) { return FBQNDriveViewGestures(x, NO); }); }
            ];
            FBQNRunAttempts(button, names, actions, 0, [NSMutableString string]);
        });
    });
}

static void FBQNOpenPanel(void) {
    UIWindow *window = FBQNKeyWindow();
    UIViewController *top = FBQNTopController(window.rootViewController);
    if (!top || top.isBeingPresented || top.isBeingDismissed) return;
    if ([top isKindOfClass:UIAlertController.class]) return;
    if ([top isKindOfClass:FBQNPanelController.class] || [top isKindOfClass:FBQNStepOneViewController.class]) return;

    FBQNPanelController *panel = [[FBQNPanelController alloc] init];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:panel];
    navigation.navigationBarHidden = YES;
    navigation.modalPresentationStyle = UIModalPresentationOverFullScreen;
    navigation.view.backgroundColor = UIColor.clearColor;
    [top presentViewController:navigation animated:YES completion:nil];
}

@interface FBQNActionProxy : NSObject
+ (instancetype)shared;
- (void)open;
- (void)openFromTap:(UITapGestureRecognizer *)gesture;
- (void)moveButton:(UIPanGestureRecognizer *)gesture;
@end

static UIButton *FBQNFindExistingButton(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                for (UIView *view in window.subviews) {
                    if ([view.accessibilityIdentifier isEqualToString:FBQNButtonIdentifier]) return (UIButton *)view;
                }
            }
        }
    }
    return nil;
}

static BOOL FBQNInstallFloatingButton(void) {
    UIButton *existing = FBQNFindExistingButton();
    if (existing) {
        [existing.superview bringSubviewToFront:existing];
        return YES;
    }

    UIWindow *window = FBQNKeyWindow();
    if (!window) return NO;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.accessibilityIdentifier = FBQNButtonIdentifier;
    button.frame = CGRectMake(window.bounds.size.width - 66.0, window.bounds.size.height * 0.56, 54.0, 54.0);
    button.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleLeftMargin;
    button.backgroundColor = [UIColor colorWithRed:0.10 green:0.39 blue:0.88 alpha:0.96];
    button.layer.cornerRadius = 27.0;
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.75].CGColor;
    [button setTitle:@"FN" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16.0];

    FBQNActionProxy *proxy = [FBQNActionProxy shared];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:proxy action:@selector(openFromTap:)];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:proxy action:@selector(moveButton:)];
    pan.minimumNumberOfTouches = 1;
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = YES;
    [tap requireGestureRecognizerToFail:pan];
    [button addGestureRecognizer:pan];
    [button addGestureRecognizer:tap];

    [window addSubview:button];
    return YES;
}

static void FBQNScheduleInstall(NSInteger attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (FBQNInstallFloatingButton()) return;
        if (attempt < 10) FBQNScheduleInstall(attempt + 1);
    });
}

@implementation FBQNActionProxy
+ (instancetype)shared {
    static FBQNActionProxy *proxy;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ proxy = [FBQNActionProxy new]; });
    return proxy;
}
- (void)open { FBQNOpenPanel(); }
- (void)openFromTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized) FBQNOpenPanel();
}
- (void)moveButton:(UIPanGestureRecognizer *)gesture {
    UIView *view = gesture.view;
    UIView *superview = view.superview;
    if (!view || !superview) return;
    CGPoint translation = [gesture translationInView:superview];
    view.center = CGPointMake(view.center.x + translation.x, view.center.y + translation.y);
    [gesture setTranslation:CGPointZero inView:superview];
    CGFloat halfW = CGRectGetWidth(view.bounds) / 2.0;
    CGFloat halfH = CGRectGetHeight(view.bounds) / 2.0;
    CGFloat x = MIN(MAX(view.center.x, halfW + 6.0), CGRectGetWidth(superview.bounds) - halfW - 6.0);
    CGFloat y = MIN(MAX(view.center.y, halfH + 50.0), CGRectGetHeight(superview.bounds) - halfH - 50.0);
    view.center = CGPointMake(x, y);
}
@end

%ctor {
    @autoreleasepool {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                              object:nil
                                                               queue:NSOperationQueue.mainQueue
                                                          usingBlock:^(__unused NSNotification *note) {
                FBQNScheduleInstall(0);
            }];
            FBQNScheduleInstall(0);
        });
    }
}
