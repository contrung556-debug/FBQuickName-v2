// FBQuickTweak v3.1221
// Chạm nút = bật/tắt tự cuộn | Nhấn giữ = menu | Kéo = di chuyển nút
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <string.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <unistd.h>
#include <stdlib.h>

#ifndef P_TRACED
#define P_TRACED 0x00000800   // SDK iOS thường thiếu sys/proc.h
#endif

#pragma mark - Profile (tách dữ liệu thật: thư mục app, UserDefaults, Keychain, WebKit)
// Profile "default" = dữ liệu gốc của app (không hook gì).

static NSString *gFBQRealHome;      // thư mục app thật
static NSString *gFBQProfile;       // profile đang dùng
static NSString *gFBQProfileHome;   // thư mục riêng của profile (nil nếu default)
static NSString *gFBQRH, *gFBQPH;   // bản chuẩn hoá (bỏ /private) để so sánh
static NSUserDefaults *gFBQDefaults;
static NSString *FBQKCPath(NSString *name);

static NSString *FBQNorm(NSString *p) {
    return [p hasPrefix:@"/private/var/"] ? [p substringFromIndex:8] : p;
}
static NSString *FBQStatePath(void) {
    NSString *home = gFBQRealHome ?: NSHomeDirectory();
    return [home stringByAppendingPathComponent:@"Library/fbq_profiles.plist"];
}
static NSMutableDictionary *FBQLoadState(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithContentsOfFile:FBQStatePath()];
    return d ?: [NSMutableDictionary dictionary];
}
static void FBQSaveState(NSDictionary *d) { [d writeToFile:FBQStatePath() atomically:YES]; }

static NSString *FBQCurrentProfile(void) {
    return gFBQProfile.length ? gFBQProfile : @"default";
}
static NSArray<NSString *> *FBQProfileList(void) {
    NSMutableArray *l = [NSMutableArray arrayWithArray:FBQLoadState()[@"list"] ?: @[]];
    if (![l containsObject:@"default"]) [l insertObject:@"default" atIndex:0];
    NSString *cur = FBQCurrentProfile();
    if (![l containsObject:cur]) [l addObject:cur];
    return l;
}
static NSString *FBQSanitizeProfileName(NSString *name) {
    if (!name.length) return nil;
    NSString *t = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_-"];
    if ([t rangeOfCharacterFromSet:[ok invertedSet]].location != NSNotFound) return nil;
    return t.length ? t : nil;
}
static BOOL FBQCreateProfile(NSString *name) {
    NSString *s = FBQSanitizeProfileName(name);
    if (!s) return NO;
    NSMutableDictionary *st = FBQLoadState();
    NSMutableArray *l = [NSMutableArray arrayWithArray:FBQProfileList()];
    if (![l containsObject:s]) [l addObject:s];
    st[@"list"] = l;
    FBQSaveState(st);
    return YES;
}
static BOOL FBQSwitchProfile(NSString *name, NSString **error) {
    NSString *s = FBQSanitizeProfileName(name);
    if (!s) { if (error) *error = @"Tên profile không hợp lệ"; return NO; }
    FBQCreateProfile(s);
    NSMutableDictionary *st = FBQLoadState();
    st[@"current"] = s;
    FBQSaveState(st);
    return YES;
}
static BOOL FBQDeleteProfile(NSString *name) {
    if (!name.length || [name isEqualToString:FBQCurrentProfile()] || [name isEqualToString:@"default"]) return NO;
    if (!FBQSanitizeProfileName(name)) return NO;
    NSMutableDictionary *st = FBQLoadState();
    NSMutableArray *l = [NSMutableArray arrayWithArray:FBQProfileList()];
    [l removeObject:name];
    st[@"list"] = l;
    NSMutableDictionary *u = [NSMutableDictionary dictionaryWithDictionary:st[@"uuids"] ?: @{}];
    [u removeObjectForKey:name];
    st[@"uuids"] = u;
    FBQSaveState(st);
    NSString *dir = [[gFBQRealHome stringByAppendingPathComponent:@"Library/FBQProfiles"] stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:FBQKCPath(name) error:nil];
    return YES;
}

#pragma mark Chuyển hướng đường dẫn

static NSString *FBQRedirect(NSString *p) {
    if (!p.length || !gFBQPH) return p;
    if ([p hasPrefix:@"~/"]) return [gFBQProfileHome stringByAppendingPathComponent:[p substringFromIndex:2]];
    NSString *q = FBQNorm(p);
    if ([q isEqualToString:gFBQRH]) return gFBQProfileHome;
    if ([q hasPrefix:gFBQPH]) return p;
    NSString *pre = [gFBQRH stringByAppendingString:@"/"];
    if ([q hasPrefix:pre]) {
        NSString *rest = [q substringFromIndex:pre.length];
        if ([rest hasPrefix:@"Library/FBQProfiles"] || [rest isEqualToString:@"Library/fbq_profiles.plist"]) return p;
        return [gFBQProfileHome stringByAppendingPathComponent:rest];
    }
    return p;
}
static NSURL *FBQRedirectURL(NSURL *u) {
    if (!u.isFileURL) return u;
    NSString *np = FBQRedirect(u.path);
    if ([np isEqualToString:u.path]) return u;
    return [NSURL fileURLWithPath:np isDirectory:YES];
}
static void FBQMkdir(NSString *p) {
    [[NSFileManager defaultManager] createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil];
}

static NSString *(*orig_NSHomeDirectory)(void);
static NSString *new_NSHomeDirectory(void) { return gFBQProfileHome ?: orig_NSHomeDirectory(); }

static NSString *(*orig_NSTemporaryDirectory)(void);
static NSString *new_NSTemporaryDirectory(void) { return [gFBQProfileHome stringByAppendingString:@"/tmp/"]; }

static NSArray<NSString *> *(*orig_NSSearchPath)(NSSearchPathDirectory, NSSearchPathDomainMask, BOOL);
static NSArray<NSString *> *new_NSSearchPath(NSSearchPathDirectory d, NSSearchPathDomainMask m, BOOL e) {
    NSArray *r = orig_NSSearchPath(d, m, e);
    NSMutableArray *o = [NSMutableArray arrayWithCapacity:r.count];
    for (NSString *p in r) [o addObject:FBQRedirect(p)];
    return o;
}

#pragma mark Keychain (sao lưu / khôi phục theo profile)

static NSArray *FBQKCClasses(void) {
    return @[(__bridge id)kSecClassGenericPassword, (__bridge id)kSecClassInternetPassword];
}
static NSArray *FBQKCKeepKeys(void) {
    return @[(__bridge id)kSecAttrAccessGroup, (__bridge id)kSecAttrAccessible, (__bridge id)kSecAttrService,
             (__bridge id)kSecAttrAccount, (__bridge id)kSecAttrServer, (__bridge id)kSecAttrProtocol,
             (__bridge id)kSecAttrPort, (__bridge id)kSecAttrPath, (__bridge id)kSecAttrAuthenticationType,
             (__bridge id)kSecAttrSecurityDomain, (__bridge id)kSecAttrLabel, (__bridge id)kSecAttrDescription,
             (__bridge id)kSecAttrComment, (__bridge id)kSecAttrCreator, (__bridge id)kSecAttrType,
             (__bridge id)kSecAttrGeneric, (__bridge id)kSecAttrIsInvisible, (__bridge id)kSecValueData];
}

static NSString *FBQKCPath(NSString *name) {
    NSString *root = [gFBQRealHome stringByAppendingPathComponent:@"Library/FBQProfiles"];
    return [root stringByAppendingPathComponent:[NSString stringWithFormat:@"_kc_%@.plist", name]];
}

static NSArray *FBQKCExport(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (id cls in FBQKCClasses()) {
        NSDictionary *q = @{ (__bridge id)kSecClass: cls,
                             (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
                             (__bridge id)kSecReturnAttributes: @YES,
                             (__bridge id)kSecReturnData: @YES };
        CFTypeRef res = NULL;
        if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &res) != errSecSuccess || !res) continue;
        NSArray *items = (__bridge_transfer NSArray *)res;
        for (NSDictionary *it in items) {
            NSMutableDictionary *d = [NSMutableDictionary dictionary];
            for (id k in FBQKCKeepKeys()) if (it[k]) d[k] = it[k];
            BOOL legacy = NO;
            for (id k in @[(__bridge id)kSecAttrService, (__bridge id)kSecAttrServer, (__bridge id)kSecAttrAccount]) {
                id v = d[k];
                if ([v isKindOfClass:NSString.class] && [(NSString *)v hasPrefix:@"fbq."]) legacy = YES;
            }
            if (legacy) continue;
            d[@"fbq_class"] = cls;
            [out addObject:d];
        }
    }
    return out;
}

static void FBQKCDelete(NSArray *items) {
    for (NSDictionary *it in items) {
        NSMutableDictionary *q = [NSMutableDictionary dictionary];
        for (id k in it) {
            if ([k isEqual:@"fbq_class"] || [k isEqual:(__bridge id)kSecValueData]) continue;
            q[k] = it[k];
        }
        q[(__bridge id)kSecClass] = it[@"fbq_class"];
        SecItemDelete((__bridge CFDictionaryRef)q);
    }
}

static void FBQKCImport(NSArray *items) {
    for (NSDictionary *it in items) {
        NSMutableDictionary *d = [it mutableCopy];
        id cls = d[@"fbq_class"];
        [d removeObjectForKey:@"fbq_class"];
        if (!cls) continue;
        d[(__bridge id)kSecClass] = cls;
        SecItemAdd((__bridge CFDictionaryRef)d, NULL);
    }
}

static BOOL FBQKCSave(NSString *name, NSArray *items) {
    FBQMkdir([gFBQRealHome stringByAppendingPathComponent:@"Library/FBQProfiles"]);
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:items
                                                           format:NSPropertyListBinaryFormat_v1_0
                                                          options:0 error:nil];
    if (!d) return NO;
    return [d writeToFile:FBQKCPath(name) options:NSDataWritingAtomic error:nil];
}

static NSArray *FBQKCLoad(NSString *name) {
    NSData *d = [NSData dataWithContentsOfFile:FBQKCPath(name)];
    id p = d ? [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:nil] : nil;
    return [p isKindOfClass:NSArray.class] ? p : @[];
}

// Clone dùng nhóm keychain riêng (đặt ở FBQTryIsolateKCGroup bên dưới)
static BOOL gFBQIsolateKC = NO;
static NSString *gFBQIsolateInfo = nil;     // kết quả, để báo bằng toast

static void FBQSyncKeychain(void) {
    if (gFBQIsolateKC) return;     // clone đã có nhóm keychain riêng: không xuất/xoá/nhập keychain nữa
    NSMutableDictionary *st = FBQLoadState();
    NSString *owner = st[@"kcOwner"] ?: @"default";
    NSString *want = FBQCurrentProfile();
    if ([owner isEqualToString:want]) return;

    NSArray *items = FBQKCExport();
    if (!FBQKCSave(owner, items)) {
        gFBQProfile = owner;
        st[@"current"] = owner;
        FBQSaveState(st);
        return;
    }
    FBQKCDelete(items);
    FBQKCImport(FBQKCLoad(want));
    st[@"kcOwner"] = want;
    FBQSaveState(st);
}

#pragma mark Hook hàm C (không cần link Substrate)

struct FBQRebinding { const char *name; void *replacement; };
static struct FBQRebinding gFBQRebs[16];
static int gFBQRebCount = 0;

static void FBQRebindSection(struct section_64 *sec, intptr_t slide, struct nlist_64 *symtab,
                             char *strtab, uint32_t *indirect, BOOL isConst) {
    uint32_t *idx = indirect + sec->reserved1;
    void **bind = (void **)((uintptr_t)slide + sec->addr);
    size_t n = sec->size / sizeof(void *);
    BOOL touched = NO;
    for (size_t i = 0; i < n; i++) {
        uint32_t si = idx[i];
        if (si == INDIRECT_SYMBOL_ABS || si == INDIRECT_SYMBOL_LOCAL ||
            si == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
        char *name = strtab + symtab[si].n_un.n_strx;
        if (!name[0] || !name[1]) continue;
        for (int k = 0; k < gFBQRebCount; k++) {
            if (strcmp(name + 1, gFBQRebs[k].name) != 0) continue;
            if (bind[i] == gFBQRebs[k].replacement) break;
            if (!touched) {
                vm_protect(mach_task_self(), (vm_address_t)bind, sec->size, 0,
                           VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
                touched = YES;
            }
            bind[i] = gFBQRebs[k].replacement;
            break;
        }
    }
    if (touched && isConst)
        vm_protect(mach_task_self(), (vm_address_t)bind, sec->size, 0, VM_PROT_READ);
}

static void FBQRebindImage(const struct mach_header *mh, intptr_t slide) {
    if (!mh || mh->magic != MH_MAGIC_64) return;
    Dl_info info;
    if (!dladdr(mh, &info) || !info.dli_fname || !strstr(info.dli_fname, ".app/")) return;
    const struct mach_header_64 *h = (const struct mach_header_64 *)mh;
    struct segment_command_64 *linkedit = NULL;
    struct symtab_command *st = NULL;
    struct dysymtab_command *dst = NULL;
    uintptr_t cur = (uintptr_t)h + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cur;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *sg = (struct segment_command_64 *)lc;
            if (strcmp(sg->segname, SEG_LINKEDIT) == 0) linkedit = sg;
        } else if (lc->cmd == LC_SYMTAB) st = (struct symtab_command *)lc;
        else if (lc->cmd == LC_DYSYMTAB) dst = (struct dysymtab_command *)lc;
        cur += lc->cmdsize;
    }
    if (!linkedit || !st || !dst || !dst->nindirectsyms) return;
    uintptr_t base = (uintptr_t)slide + linkedit->vmaddr - linkedit->fileoff;
    struct nlist_64 *symtab = (struct nlist_64 *)(base + st->symoff);
    char *strtab = (char *)(base + st->stroff);
    uint32_t *indirect = (uint32_t *)(base + dst->indirectsymoff);

    cur = (uintptr_t)h + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cur;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *sg = (struct segment_command_64 *)lc;
            BOOL isConst = strcmp(sg->segname, "__DATA_CONST") == 0;
            if (isConst || strcmp(sg->segname, "__DATA") == 0) {
                struct section_64 *secs = (struct section_64 *)((uintptr_t)sg + sizeof(struct segment_command_64));
                for (uint32_t j = 0; j < sg->nsects; j++) {
                    uint32_t type = secs[j].flags & SECTION_TYPE;
                    if (type == S_LAZY_SYMBOL_POINTERS || type == S_NON_LAZY_SYMBOL_POINTERS)
                        FBQRebindSection(&secs[j], slide, symtab, strtab, indirect, isConst);
                }
            }
        }
        cur += lc->cmdsize;
    }
}

static void FBQRebind(const char *name, void *repl) {
    if (gFBQRebCount >= 16) return;
    gFBQRebs[gFBQRebCount].name = name;
    gFBQRebs[gFBQRebCount].replacement = repl;
    gFBQRebCount++;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ _dyld_register_func_for_add_image(FBQRebindImage); });
    for (uint32_t i = 0; i < _dyld_image_count(); i++)
        FBQRebindImage(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
}

typedef void (*FBQMSHookFn)(void *symbol, void *replace, void **result);

static void FBQHookFunc(const char *name, void *repl, void **orig) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (!sym) return;
    FBQMSHookFn ms = (FBQMSHookFn)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (ms) { ms(sym, repl, orig); return; }
    *orig = sym;
    FBQRebind(name, repl);
}

#pragma mark Sửa nhóm Keychain cho bản sideload

static NSString *gFBQRealKCGroup;

static void FBQResolveKCGroup(void) {
    NSString *acc = [NSUUID UUID].UUIDString;
    NSDictionary *add = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                           (__bridge id)kSecAttrService: @"fbq.probe",
                           (__bridge id)kSecAttrAccount: acc,
                           (__bridge id)kSecValueData: [@"x" dataUsingEncoding:NSUTF8StringEncoding],
                           (__bridge id)kSecReturnAttributes: @YES };
    CFTypeRef res = NULL;
    if (SecItemAdd((__bridge CFDictionaryRef)add, &res) == errSecSuccess && res) {
        NSDictionary *attrs = (__bridge_transfer NSDictionary *)res;
        id g = attrs[(__bridge id)kSecAttrAccessGroup];
        if ([g isKindOfClass:NSString.class] && [(NSString *)g length]) gFBQRealKCGroup = g;
    }
    SecItemDelete((__bridge CFDictionaryRef)@{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                                              (__bridge id)kSecAttrService: @"fbq.probe",
                                              (__bridge id)kSecAttrAccount: acc });
}

// Bản clone (Info.plist có khoá FBQCloneProfile) dùng nhóm keychain riêng: <TeamID>.fbq.<tên>.
// Nhờ vậy clone và app chính không chung keychain dù ký cùng một chứng chỉ.

static void FBQTryIsolateKCGroup(void) {
    id tagObj = [NSBundle.mainBundle objectForInfoDictionaryKey:@"FBQCloneProfile"];
    if (![tagObj isKindOfClass:NSString.class] || ![(NSString *)tagObj length]) return;   // app chính: giữ nguyên
    NSString *tag = [(NSString *)tagObj stringByReplacingOccurrencesOfString:@"." withString:@"-"];
    NSString *prefix = [gFBQRealKCGroup componentsSeparatedByString:@"."].firstObject;
    if (!prefix.length) { gFBQIsolateInfo = @"Clone: không đọc được TeamID của nhóm keychain"; return; }
    NSString *cand = [NSString stringWithFormat:@"%@.fbq.%@", prefix, tag];
    NSString *acc = [NSUUID UUID].UUIDString;
    NSDictionary *add = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                           (__bridge id)kSecAttrService: @"fbq.probe",
                           (__bridge id)kSecAttrAccount: acc,
                           (__bridge id)kSecAttrAccessGroup: cand,
                           (__bridge id)kSecValueData: [@"x" dataUsingEncoding:NSUTF8StringEncoding] };
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (st == errSecSuccess) {
        SecItemDelete((__bridge CFDictionaryRef)@{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                                                  (__bridge id)kSecAttrService: @"fbq.probe",
                                                  (__bridge id)kSecAttrAccount: acc,
                                                  (__bridge id)kSecAttrAccessGroup: cand });
        gFBQRealKCGroup = cand;
        gFBQIsolateKC = YES;
        gFBQIsolateInfo = [NSString stringWithFormat:@"Clone: keychain riêng (%@)", cand];
    } else {
        gFBQIsolateInfo = [NSString stringWithFormat:@"Clone: KHÔNG tách được keychain (lỗi %d, chứng chỉ không cho nhóm riêng)", (int)st];
    }
}

static NSDictionary *FBQFixGroup(CFDictionaryRef cf) {
    NSDictionary *q = (__bridge NSDictionary *)cf;
    if (![q isKindOfClass:NSDictionary.class] || !gFBQRealKCGroup.length) return q;
    id g = q[(__bridge id)kSecAttrAccessGroup];
    if (gFBQIsolateKC) {
        // Bản clone: ép mọi thao tác về nhóm riêng, kể cả khi app không nêu nhóm
        if (q[(__bridge id)kSecValuePersistentRef]) return q;
        if ([g isKindOfClass:NSString.class] && [(NSString *)g isEqualToString:gFBQRealKCGroup]) return q;
        NSMutableDictionary *m = [q mutableCopy];
        m[(__bridge id)kSecAttrAccessGroup] = gFBQRealKCGroup;
        return m;
    }
    if (![g isKindOfClass:NSString.class] || [g isEqualToString:gFBQRealKCGroup]) return q;
    NSMutableDictionary *m = [q mutableCopy];
    m[(__bridge id)kSecAttrAccessGroup] = gFBQRealKCGroup;
    return m;
}

static OSStatus (*fbq_orig_SecItemAdd)(CFDictionaryRef, CFTypeRef *);
static OSStatus fbq_new_SecItemAdd(CFDictionaryRef a, CFTypeRef *r) {
    return fbq_orig_SecItemAdd((__bridge CFDictionaryRef)FBQFixGroup(a), r);
}
static OSStatus (*fbq_orig_SecItemCopyMatching)(CFDictionaryRef, CFTypeRef *);
static OSStatus fbq_new_SecItemCopyMatching(CFDictionaryRef q, CFTypeRef *r) {
    return fbq_orig_SecItemCopyMatching((__bridge CFDictionaryRef)FBQFixGroup(q), r);
}
static OSStatus (*fbq_orig_SecItemUpdate)(CFDictionaryRef, CFDictionaryRef);
static OSStatus fbq_new_SecItemUpdate(CFDictionaryRef q, CFDictionaryRef u) {
    return fbq_orig_SecItemUpdate((__bridge CFDictionaryRef)FBQFixGroup(q), (__bridge CFDictionaryRef)FBQFixGroup(u));
}
static OSStatus (*fbq_orig_SecItemDelete)(CFDictionaryRef);
static OSStatus fbq_new_SecItemDelete(CFDictionaryRef q) {
    return fbq_orig_SecItemDelete((__bridge CFDictionaryRef)FBQFixGroup(q));
}

static void FBQInstallKeychainFix(void) {
    FBQResolveKCGroup();
    if (!gFBQRealKCGroup.length) return;
    FBQTryIsolateKCGroup();
    FBQHookFunc("SecItemAdd", (void *)fbq_new_SecItemAdd, (void **)&fbq_orig_SecItemAdd);
    FBQHookFunc("SecItemCopyMatching", (void *)fbq_new_SecItemCopyMatching, (void **)&fbq_orig_SecItemCopyMatching);
    FBQHookFunc("SecItemUpdate", (void *)fbq_new_SecItemUpdate, (void **)&fbq_orig_SecItemUpdate);
    FBQHookFunc("SecItemDelete", (void *)fbq_new_SecItemDelete, (void **)&fbq_orig_SecItemDelete);
}

#pragma mark Hook Objective-C

static void FBQHookInstance(Class c, SEL sel, id (^make)(IMP orig)) {
    Method m = class_getInstanceMethod(c, sel); if (!m) return;
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(make(orig)));
}
static void FBQHookClass(Class c, SEL sel, id (^make)(IMP orig)) {
    Method m = class_getClassMethod(c, sel); if (!m) return;
    IMP orig = method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(make(orig)));
}

static void FBQInstallObjCHooks(void) {
    NSString *profile = gFBQProfile;

    NSString *suite = [NSString stringWithFormat:@"%@.fbq.%@", NSBundle.mainBundle.bundleIdentifier ?: @"app", profile];
    gFBQDefaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    FBQHookClass(NSUserDefaults.class, @selector(standardUserDefaults), ^id(IMP orig) {
        return ^id(id cls) { return gFBQDefaults; };
    });

    FBQHookInstance(NSFileManager.class, @selector(URLsForDirectory:inDomains:), ^id(IMP orig) {
        return ^NSArray *(NSFileManager *fm, NSSearchPathDirectory d, NSSearchPathDomainMask m) {
            NSArray *r = ((NSArray *(*)(id, SEL, NSSearchPathDirectory, NSSearchPathDomainMask))orig)(fm, @selector(URLsForDirectory:inDomains:), d, m);
            NSMutableArray *o = [NSMutableArray array];
            for (NSURL *u in r) [o addObject:FBQRedirectURL(u)];
            return o;
        };
    });
    FBQHookInstance(NSFileManager.class, @selector(URLForDirectory:inDomain:appropriateForURL:create:error:), ^id(IMP orig) {
        return ^NSURL *(NSFileManager *fm, NSSearchPathDirectory d, NSSearchPathDomainMask m, NSURL *ap, BOOL c, NSError **e) {
            NSURL *u = ((NSURL *(*)(id, SEL, NSSearchPathDirectory, NSSearchPathDomainMask, NSURL *, BOOL, NSError **))orig)
                (fm, @selector(URLForDirectory:inDomain:appropriateForURL:create:error:), d, m, ap, c, e);
            NSURL *n = FBQRedirectURL(u);
            if (n && c) FBQMkdir(n.path);
            return n;
        };
    });
    FBQHookInstance(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:), ^id(IMP orig) {
        return ^NSURL *(NSFileManager *fm, NSString *gid) {
            NSURL *u = ((NSURL *(*)(id, SEL, NSString *))orig)(fm, @selector(containerURLForSecurityApplicationGroupIdentifier:), gid);
            if (!u || !gid.length) return u;
            NSString *p = [[gFBQProfileHome stringByAppendingPathComponent:@"AppGroup"] stringByAppendingPathComponent:gid];
            FBQMkdir(p);
            return [NSURL fileURLWithPath:p isDirectory:YES];
        };
    });
    FBQHookInstance(NSFileManager.class, @selector(temporaryDirectory), ^id(IMP orig) {
        return ^NSURL *(NSFileManager *fm) {
            return [NSURL fileURLWithPath:[gFBQProfileHome stringByAppendingString:@"/tmp/"] isDirectory:YES];
        };
    });

    // WebKit: ĐÃ TẮT phần kho dữ liệu web riêng theo từng profile (WKWebsiteDataStore
    // dataStoreForIdentifier:). API này cần một số quyền (entitlement) mà bản ký lại qua
    // ESign/AltStore thường không có, nên lúc WebKit dựng kho dữ liệu riêng rất dễ crash
    // ngay khi app vừa mở lại ở profile vừa chuyển sang. Library đã được chuyển hướng theo
    // profile ở trên (bao gồm cả ~/Library/WebKit) nên việc tách theo profile vẫn có tác
    // dụng dù không bật phần này.
}

__attribute__((constructor(101))) static void FBQProfilesBoot(void) {
    @autoreleasepool {
        gFBQRealHome = NSHomeDirectory();
        NSString *cur = FBQSanitizeProfileName(FBQLoadState()[@"current"]);
        gFBQProfile = cur.length ? cur : @"default";

        if (![gFBQProfile isEqualToString:@"default"]) {
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *flag = [gFBQRealHome stringByAppendingPathComponent:@"Library/fbq_boot.flag"];
            if ([fm fileExistsAtPath:flag]) {
                [fm removeItemAtPath:flag error:nil];
                NSMutableDictionary *st = FBQLoadState();
                st[@"current"] = @"default";
                st[@"crashRevert"] = @YES;
                FBQSaveState(st);
                gFBQProfile = @"default";
            } else {
                [@"1" writeToFile:flag atomically:YES encoding:NSUTF8StringEncoding error:nil];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [[NSFileManager defaultManager] removeItemAtPath:flag error:nil];
                });
            }
        }

        FBQInstallKeychainFix();
        FBQSyncKeychain();
        if ([gFBQProfile isEqualToString:@"default"]) return;

        NSString *root = [gFBQRealHome stringByAppendingPathComponent:@"Library/FBQProfiles"];
        gFBQProfileHome = [root stringByAppendingPathComponent:gFBQProfile];
        for (NSString *sub in @[@"Documents", @"Library/Caches", @"Library/Application Support",
                                @"Library/Preferences", @"tmp"])
            FBQMkdir([gFBQProfileHome stringByAppendingPathComponent:sub]);

        gFBQRH = FBQNorm(gFBQRealHome);
        gFBQPH = FBQNorm(gFBQProfileHome);

        FBQHookFunc("NSHomeDirectory", (void *)new_NSHomeDirectory, (void **)&orig_NSHomeDirectory);
        FBQHookFunc("NSTemporaryDirectory", (void *)new_NSTemporaryDirectory, (void **)&orig_NSTemporaryDirectory);
        FBQHookFunc("NSSearchPathForDirectoriesInDomains", (void *)new_NSSearchPath, (void **)&orig_NSSearchPath);
        FBQInstallObjCHooks();
    }
}

static double Rand01(void) { return arc4random_uniform(10000) / 10000.0; }

#pragma mark - Cài đặt

static NSUserDefaults *Defs(void) { return NSUserDefaults.standardUserDefaults; }
static double CfgMin(void)      { return [Defs() doubleForKey:@"fbq.min"]; }
static double CfgMax(void)      { return [Defs() doubleForKey:@"fbq.max"]; }
static double CfgChance(void)   { return [Defs() doubleForKey:@"fbq.chance"]; }
static NSInteger CfgLimit(void) { return [Defs() integerForKey:@"fbq.limit"]; }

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

static NSInteger CfgGroupLimit(void) { return [Defs() integerForKey:@"fbq.glimit"]; }
static NSInteger GroupsToday(void) {
    if (![[Defs() stringForKey:@"fbq.gday"] isEqualToString:TodayKey()]) {
        [Defs() setObject:TodayKey() forKey:@"fbq.gday"]; [Defs() setInteger:0 forKey:@"fbq.groups"];
    }
    return [Defs() integerForKey:@"fbq.groups"];
}
static void BumpGroups(void) { [Defs() setInteger:GroupsToday() + 1 forKey:@"fbq.groups"]; }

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

#pragma mark - Lưu UID Nhóm GYSJ (NSUserDefaults + file .txt)

static NSString *const kFBQuickJoinedGroupsDefaultsKey = @"FBQuick_JoinedGroupUIDs";

static NSString *FBQuickJoinedGroupsFilePath(void) {
    NSString *base = gFBQProfileHome ?: (gFBQRealHome ?: NSHomeDirectory());
    return [base stringByAppendingPathComponent:@"Documents/FBQuick_joined_groups.txt"];
}

static NSString *FBQuickSanitizeGroupUID(id raw) {
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [[(NSString *)raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
    if (trimmed.length < 5 || trimmed.length > 20) return nil;
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    if ([trimmed rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return nil;
    return trimmed;
}

static NSString *FBQuickExtractGroupUIDFromIdentifier(NSString *aid) {
    static NSString *const kPrefix = @"gysj-button-group-";
    if (![aid isKindOfClass:[NSString class]] || ![aid hasPrefix:kPrefix]) return nil;
    return FBQuickSanitizeGroupUID([aid substringFromIndex:kPrefix.length]);
}

static NSString *FBQuickExtractGroupUIDFromView(UIView *btn) {
    UIView *cur = btn;
    int steps = 0;
    while (cur && steps < 10) {
        NSString *uid = FBQuickExtractGroupUIDFromIdentifier(cur.accessibilityIdentifier);
        if (uid.length) return uid;
        cur = cur.superview;
        steps++;
    }
    return nil;
}

static NSOrderedSet<NSString *> *FBQuickReadUIDsFromFile(NSString *path) {
    NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) return set;

    NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!content.length) return set;

    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *line in lines) {
        NSString *uid = FBQuickSanitizeGroupUID(line);
        if (uid) [set addObject:uid];
    }
    return set;
}

static BOOL FBQuickWriteUIDsToFileAtomic(NSOrderedSet<NSString *> *uids, NSString *path) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [path stringByDeletingLastPathComponent];
    if (dir.length && ![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSString *body = uids.count > 0
        ? [[[uids array] componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"]
        : @"";
    NSError *err = nil;
    BOOL ok = [body writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (!ok) {
        NSLog(@"[FBQuick] Loi ghi UID txt (%@): %@", path, err.localizedDescription);
    }
    return ok;
}

static NSMutableOrderedSet<NSString *> *FBQuickLoadAllJoinedUIDs(void) {
    NSMutableOrderedSet<NSString *> *merged = [NSMutableOrderedSet orderedSet];
    NSArray *defsArr = [Defs() arrayForKey:kFBQuickJoinedGroupsDefaultsKey];
    for (id item in defsArr) {
        NSString *uid = FBQuickSanitizeGroupUID(item);
        if (uid) [merged addObject:uid];
    }
    [merged unionOrderedSet:FBQuickReadUIDsFromFile(FBQuickJoinedGroupsFilePath())];
    return merged;
}

static BOOL FBQuickHasJoinedGroupUID(NSString *rawUID) {
    NSString *uid = FBQuickSanitizeGroupUID(rawUID);
    if (!uid.length) return NO;
    return [FBQuickLoadAllJoinedUIDs() containsObject:uid];
}

static BOOL FBQuickSaveJoinedGroupUID(NSString *rawUID) {
    NSString *uid = FBQuickSanitizeGroupUID(rawUID);
    if (!uid.length) return NO;

    NSMutableOrderedSet<NSString *> *merged = FBQuickLoadAllJoinedUIDs();
    if ([merged containsObject:uid]) {
        return YES;
    }
    [merged addObject:uid];

    NSUserDefaults *ud = Defs();
    [ud setObject:[merged array] forKey:kFBQuickJoinedGroupsDefaultsKey];
    [ud synchronize];

    return FBQuickWriteUIDsToFileAtomic(merged, FBQuickJoinedGroupsFilePath());
}

#pragma mark - Dò URL Scheme

static NSString *FBQURLSnifferLogPath(void) {
    NSString *base = gFBQProfileHome ?: NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"tmp/fbq_urls.log"];
}

static void FBQAppendURLLogLine(NSString *line) {
    if (!line.length) return;
    NSLog(@"%@", line);
    NSString *path = FBQURLSnifferLogPath();
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        fh = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static __thread BOOL sFBQInLog = NO;

static void FBQLogCapturedURL(NSString *source, NSURL *url) {
    if (!url || sFBQInLog) return;
    NSString *absStr = url.absoluteString ?: @"";
    if (!absStr.length) return;
    NSString *sch = [(url.scheme ?: @"") lowercaseString];
    if ([sch isEqualToString:@"http"] || [sch isEqualToString:@"https"] || [sch isEqualToString:@"file"]) return;

    sFBQInLog = YES;
    NSString *line = [NSString stringWithFormat:@"[FBQ-URL][%@] %@\n", source, absStr];
    FBQAppendURLLogLine(line);
    sFBQInLog = NO;
}

static NSString *FBQReadCapturedURLs(NSUInteger maxChars) {
    NSString *path = FBQURLSnifferLogPath();
    NSString *raw = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!raw.length) return @"(Chưa ghi nhận URL scheme nào)";
    if (maxChars > 0 && raw.length > maxChars) {
        return [raw substringFromIndex:(raw.length - maxChars)];
    }
    return raw;
}

static void FBQInstallURLSniffer(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SEL selOpen = @selector(openURL:options:completionHandler:);
        Method mOpen = class_getInstanceMethod(UIApplication.class, selOpen);
        if (mOpen) {
            IMP origOpen = method_getImplementation(mOpen);
            method_setImplementation(mOpen, imp_implementationWithBlock(^void(UIApplication *app, NSURL *url, NSDictionary *opts, void (^comp)(BOOL)) {
                FBQLogCapturedURL(@"openURL", url);
                ((void (*)(id, SEL, id, id, id))origOpen)(app, selOpen, url, opts, comp);
            }));
        }

        SEL selSetStr = @selector(setString:);
        Method mSetStr = class_getInstanceMethod(UIPasteboard.class, selSetStr);
        if (mSetStr) {
            IMP origSetStr = method_getImplementation(mSetStr);
            method_setImplementation(mSetStr, imp_implementationWithBlock(^void(UIPasteboard *pb, NSString *str) {
                if (str.length && str.length < 500 && !sFBQInLog) {
                    sFBQInLog = YES;
                    FBQAppendURLLogLine([NSString stringWithFormat:@"[FBQ-COPY] %@\n", str]);
                    sFBQInLog = NO;
                }
                ((void (*)(id, SEL, id))origSetStr)(pb, selSetStr, str);
            }));
        }
        SEL selSetURL = @selector(setURL:);
        Method mSetURL = class_getInstanceMethod(UIPasteboard.class, selSetURL);
        if (mSetURL) {
            IMP origSetURL = method_getImplementation(mSetURL);
            method_setImplementation(mSetURL, imp_implementationWithBlock(^void(UIPasteboard *pb, NSURL *u) {
                if (u && !sFBQInLog) {
                    sFBQInLog = YES;
                    FBQAppendURLLogLine([NSString stringWithFormat:@"[FBQ-COPY] %@\n", u.absoluteString ?: @""]);
                    sFBQInLog = NO;
                }
                ((void (*)(id, SEL, id))origSetURL)(pb, selSetURL, u);
            }));
        }

        SEL selInitStr = @selector(initWithString:);
        Method mInit = class_getInstanceMethod(NSURL.class, selInitStr);
        if (mInit) {
            IMP origInit = method_getImplementation(mInit);
            method_setImplementation(mInit, imp_implementationWithBlock(^id(NSURL *selfObj, NSString *str) {
                NSURL *res = ((id (*)(id, SEL, id))origInit)(selfObj, selInitStr, str);
                if (str.length && ![str hasPrefix:@"http://"] && ![str hasPrefix:@"https://"]) {
                    FBQLogCapturedURL(@"NSURL", res);
                }
                return res;
            }));
        }
    });
}

#pragma mark - Dò UID / ID Nhóm

static NSString *FBQGroupNameInRow(UIView *row) {
    if (!row) return @"";
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CollectStringsDeep(row, texts, visited, 0);
    for (NSString *t in texts) {
        NSString *l = Norm(t);
        if (!l.length) continue;
        if ([l hasPrefix:Norm(@"ghim nhóm")] || [l hasPrefix:@"pin group"]) continue;
        if ([l containsString:Norm(@"bài viết mới")] || [l containsString:@"new post"]) continue;
        return t;
    }
    return @"";
}

static NSString *FBQExtractNumericGroupID(NSString *text) {
    if (!text.length) return nil;
    NSArray<NSString *> *patterns = @[
        @"(?:group[_-]?id|groups/|profile/)(\\d{6,20})",
        @"\\b(\\d{9,20})\\b"
    ];
    for (NSString *pat in patterns) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionCaseInsensitive error:nil];
        NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (m && m.numberOfRanges >= 2) {
            return [text substringWithRange:[m rangeAtIndex:1]];
        }
    }
    return nil;
}

static void FBQInspectObjectForGroupID(id obj, NSMutableString *out, NSMutableArray<NSString *> *foundIDs, NSHashTable *seen, int depth) {
    if (!obj || depth > 2) return;
    if ([seen containsObject:obj]) return;
    [seen addObject:obj];

    @try {
        Class cls = [obj class];
        unsigned int ivarCount = 0;
        Ivar *ivars = class_copyIvarList(cls, &ivarCount);
        for (unsigned int i = 0; i < ivarCount && i < 30; i++) {
            const char *iname = ivar_getName(ivars[i]);
            if (!iname) continue;
            const char *enc = ivar_getTypeEncoding(ivars[i]);
            if (!enc || enc[0] != '@') continue;
            NSString *key = [NSString stringWithUTF8String:iname];
            NSString *low = [key lowercaseString];
            BOOL interesting = [low containsString:@"id"] || [low containsString:@"group"] ||
                               [low containsString:@"uid"] || [low containsString:@"model"] ||
                               [low containsString:@"item"] || [low containsString:@"url"] ||
                               [low containsString:@"uri"] || [low containsString:@"context"];
            if (!interesting) continue;

            id val = object_getIvar(obj, ivars[i]);
            if ([val isKindOfClass:NSString.class]) {
                NSString *s = (NSString *)val;
                if (s.length && s.length < 160) {
                    [out appendFormat:@"    ivar %@ = \"%@\"\n", key, s];
                    NSString *gid = FBQExtractNumericGroupID(s);
                    if (gid.length && ![foundIDs containsObject:gid]) [foundIDs addObject:gid];
                }
            } else if ([val isKindOfClass:NSNumber.class]) {
                NSString *s = [(NSNumber *)val stringValue];
                [out appendFormat:@"    ivar %@ = %@\n", key, s];
                if (s.length >= 8 && ![foundIDs containsObject:s]) [foundIDs addObject:s];
            } else if (val && ([low containsString:@"model"] || [low containsString:@"group"] || [low containsString:@"item"])) {
                [out appendFormat:@"    ivar %@ = <%@>\n", key, NSStringFromClass([val class])];
                FBQInspectObjectForGroupID(val, out, foundIDs, seen, depth + 1);
            }
        }
        if (ivars) free(ivars);
    } @catch (__unused NSException *e) {}
}

static NSMutableDictionary<NSString *, NSArray<NSString *> *> *gFBQGroupIDs;

static NSString *FBQDecodeBase64ID(NSString *s) {
    if (s.length < 8 || s.length > 120) return nil;
    NSString *t = [[s stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
                   stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (t.length % 4) t = [t stringByAppendingString:@"="];
    NSData *d = [[NSData alloc] initWithBase64EncodedString:t options:0];
    if (!d.length) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static void FBQHarvest(id obj, NSString *path, NSMutableArray<NSString *> *ids, NSMutableArray<NSString *> *best,
                       NSMutableString *log, NSHashTable *seen, int depth) {
    if (!obj || depth > 5) return;
    @try {
        BOOL strong = [[path lowercaseString] containsString:@"group"];
        if ([obj isKindOfClass:NSString.class]) {
            NSString *s = (NSString *)obj;
            if (!s.length || s.length > 200) return;
            NSString *gid = FBQExtractNumericGroupID(s);
            if (!gid.length) {
                NSString *dec = FBQDecodeBase64ID(s);
                if (dec.length) gid = FBQExtractNumericGroupID(dec);
            }
            if (gid.length && ![ids containsObject:gid]) {
                [ids addObject:gid];
                if (strong && ![best containsObject:gid]) [best addObject:gid];
                [log appendFormat:@"    %@ = \"%@\" -> %@\n", path, s, gid];
            }
            return;
        }
        if ([obj isKindOfClass:NSNumber.class]) {
            NSString *s = [(NSNumber *)obj stringValue];
            if (s.length >= 9 && s.length <= 20 && ![ids containsObject:s]) {
                [ids addObject:s];
                if (strong && ![best containsObject:s]) [best addObject:s];
                [log appendFormat:@"    %@ = %@\n", path, s];
            }
            return;
        }
        if ([obj isKindOfClass:NSURL.class]) {
            FBQHarvest([(NSURL *)obj absoluteString], path, ids, best, log, seen, depth + 1);
            return;
        }
        if ([seen containsObject:obj]) return;
        [seen addObject:obj];
        if ([obj isKindOfClass:NSDictionary.class]) {
            NSUInteger n = 0;
            for (id k in (NSDictionary *)obj) {
                if (n++ > 40) break;
                FBQHarvest(((NSDictionary *)obj)[k], [NSString stringWithFormat:@"%@[%@]", path, k],
                           ids, best, log, seen, depth + 1);
            }
            return;
        }
        if ([obj isKindOfClass:NSArray.class]) {
            NSUInteger i = 0;
            for (id e in (NSArray *)obj) {
                if (i++ > 40) break;
                FBQHarvest(e, [NSString stringWithFormat:@"%@[%lu]", path, (unsigned long)i], ids, best, log, seen, depth + 1);
            }
            return;
        }
        NSString *cn = NSStringFromClass([obj class]);
        if ([cn hasPrefix:@"UI"] || [cn hasPrefix:@"CA"] || [cn hasPrefix:@"NS"] ||
            [cn hasPrefix:@"__NS"] || [cn hasPrefix:@"_NS"]) return;

        int visited = 0;
        for (Class c = [obj class]; c && c != NSObject.class && visited < 80; c = class_getSuperclass(c)) {
            unsigned int cnt = 0;
            Ivar *iv = class_copyIvarList(c, &cnt);
            for (unsigned int i = 0; i < cnt && visited < 80; i++, visited++) {
                const char *enc = ivar_getTypeEncoding(iv[i]);
                if (!enc || enc[0] != '@' || enc[1] == '?') continue;
                id val = object_getIvar(obj, iv[i]);
                if (!val) continue;
                const char *nm = ivar_getName(iv[i]);
                FBQHarvest(val, [NSString stringWithFormat:@"%@.%s", path, nm ?: "?"], ids, best, log, seen, depth + 1);
            }
            if (iv) free(iv);
        }
    } @catch (__unused NSException *e) {}
}

static void FBQHarvestRowModel(UIView *row, NSMutableString *log, NSMutableArray<NSString *> *ids,
                               NSMutableArray<NSString *> *best) {
    @try {
        UICollectionViewCell *cell = nil; UICollectionView *cv = nil;
        for (UIView *cur = row; cur; cur = cur.superview) {
            if (!cell && [cur isKindOfClass:UICollectionViewCell.class]) cell = (UICollectionViewCell *)cur;
            if ([cur isKindOfClass:UICollectionView.class]) { cv = (UICollectionView *)cur; break; }
        }
        if (!cell || !cv) { [log appendString:@"  (không thấy cell/collectionView)\n"]; return; }
        NSIndexPath *ip = [cv indexPathForCell:cell];
        id ds = cv.dataSource, dg = cv.delegate;
        [log appendFormat:@"  collectionView=%@ dataSource=%@ delegate=%@ indexPath=%@\n",
         NSStringFromClass(cv.class), ds ? NSStringFromClass([ds class]) : @"nil",
         dg ? NSStringFromClass([dg class]) : @"nil", ip];
        if (!ip) return;

        SEL sel = NSSelectorFromString(@"modelForItemAtIndexPath:");
        id model = nil;
        if (ds && [ds respondsToSelector:sel]) model = ((id (*)(id, SEL, id))objc_msgSend)(ds, sel, ip);
        if (!model && dg && [dg respondsToSelector:sel]) model = ((id (*)(id, SEL, id))objc_msgSend)(dg, sel, ip);
        if (!model) { [log appendString:@"  (không lấy được model qua modelForItemAtIndexPath:)\n"]; return; }
        [log appendFormat:@"  model=<%@>\n", NSStringFromClass([model class])];

        NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        for (NSString *n in @[@"groupID", @"groupId", @"legacyGroupID", @"groupIdentifier",
                              @"identifier", @"uid", @"id", @"ID", @"nodeID", @"objectID"]) {
            SEL s = NSSelectorFromString(n);
            Method m = class_getInstanceMethod([model class], s);
            if (!m) continue;
            char rt[16]; method_getReturnType(m, rt, sizeof(rt));
            if (rt[0] != '@') continue;
            id v = ((id (*)(id, SEL))objc_msgSend)(model, s);
            FBQHarvest(v, [@"-" stringByAppendingString:n], ids, best, log, seen, 2);
        }
        FBQHarvest(model, @"model", ids, best, log, seen, 0);
    } @catch (__unused NSException *e) {}
}

static NSString *FBQDumpGroupCellsRuntime(UIWindow *win) {
    if (!win) return @"";
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);
    NSMutableString *info = [NSMutableString stringWithString:@"\n== GROUP ROWS RUNTIME INSPECT ==\n"];
    NSInteger idx = 0;
    for (UIView *v in all) {
        if (![v.accessibilityIdentifier isEqualToString:@"your-groups-row-component"]) continue;
        NSString *gname = FBQGroupNameInRow(v);
        NSMutableArray<NSString *> *found = [NSMutableArray array];
        NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        NSMutableString *detail = [NSMutableString string];

        NSMutableArray<NSString *> *bestIDs = [NSMutableArray array];
        FBQHarvestRowModel(v, detail, found, bestIDs);
        FBQInspectObjectForGroupID(v, detail, found, seen, 0);
        UIView *cur = v.superview;
        int up = 0;
        while (cur && cur != win && up < 8) {
            NSString *cname = NSStringFromClass(cur.class);
            if ([cname containsString:@"Cell"] || [cname containsString:@"Hosting"] || [cname containsString:@"Controller"]) {
                [detail appendFormat:@"  ancestor(%d): %@\n", up, cname];
                FBQInspectObjectForGroupID(cur, detail, found, seen, 0);
            }
            cur = cur.superview;
            up++;
        }

        NSArray<NSString *> *shown = bestIDs.count ? bestIDs : found;
        NSString *idsJoined = shown.count ? [shown componentsJoinedByString:@", "] : @"(không thấy ID số)";
        [info appendFormat:@"[Row #%ld] name=\"%@\" -> candidates=[%@]\n%@",
         (long)idx++, gname, idsJoined, detail];
    }
    return info;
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
        AVPlayer *p = l.player; AVAsset *ast = p.currentItem.asset;
        NSString *u = @"(không phải URL asset)";
        if ([ast isKindOfClass:AVURLAsset.class]) {
            NSURL *url = ((AVURLAsset *)ast).URL;
            u = [NSString stringWithFormat:@"%@://%@%@", url.scheme, url.host, url.path];
        }
        [out appendFormat:@"area=%.0f rate=%.2f dur=%.1f cur=%.1f asset=%@ url=%@\n",
            VisibleArea(w, l), p.rate, CMTimeGetSeconds(p.currentItem.duration), CMTimeGetSeconds(p.currentTime),
            NSStringFromClass(ast.class), u];
    }

    [out appendString:FBQDumpGroupCellsRuntime(w)];
    [out appendFormat:@"\n== CAPTURED URL SCHEMES ==\n%@\n", FBQReadCapturedURLs(4000)];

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
    for (NSString *ok in @[@"thêm bạn bè", @"add friend", @"kết bạn", @"gửi lời mời kết bạn", @"send friend request"])
        if ([l hasPrefix:Norm(ok)]) return YES;
    return NO;
}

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

static UIView *FindGroupCellContainer(UIView *btn, UIWindow *win) {
    UIView *cur = btn.superview;
    UIView *fallback = btn.superview;
    int steps = 0;
    while (cur && cur != win && steps < 14) {
        CGRect r = [cur convertRect:cur.bounds toView:win];
        if (r.size.width >= win.bounds.size.width * 0.85 && r.size.height >= 60 && r.size.height <= 140) {
            fallback = cur;
        }
        cur = cur.superview;
        steps++;
    }
    return fallback;
}

static NSString *GroupTitleForJoinButton(UIView *btn, UIWindow *win) {
    UIView *container = FindGroupCellContainer(btn, win);
    if (!container) return @"";
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CollectStringsDeep(container, texts, visited, 0);
    for (NSString *t in texts) {
        NSString *l = Norm(t);
        if (!l.length || [l hasPrefix:Norm(@"tham gia")] || [l hasPrefix:@"join"]) continue;
        return t;
    }
    return @"";
}

static BOOL FBQActivateView(UIView *v) {
    if (!v) return NO;
    if ([v accessibilityActivate]) return YES;
    if ([v isKindOfClass:UIControl.class]) {
        [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    }
    UIView *cur = v;
    for (int i = 0; i < 6 && cur; i++) {
        for (UIGestureRecognizer *gr in cur.gestureRecognizers) {
            if (!gr.enabled) continue;
            if ([gr isKindOfClass:UITapGestureRecognizer.class]) {
                @try {
                    NSArray *targets = [gr valueForKey:@"_targets"];
                    for (id t in targets) {
                        id target = [t valueForKey:@"_target"];
                        id av = [t valueForKey:@"_action"];
                        SEL action = NULL;
                        if ([av isKindOfClass:NSString.class]) {
                            action = NSSelectorFromString((NSString *)av);
                        } else if ([av isKindOfClass:NSValue.class]) {
                            [(NSValue *)av getValue:&action size:sizeof(SEL)];
                        }
                        if (target && action && [target respondsToSelector:action]) {
                            ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                            return YES;
                        }
                    }
                } @catch (__unused NSException *e) {}
            }
        }
        cur = cur.superview;
    }
    return NO;
}

#pragma mark - License (gọi API Vercel bạn tự host, xem /api/license trong backend)

#define FBQ_LICENSE_ENDPOINT @"https://nkfb.vercel.app/api/license"
#define FBQ_LICENSE_RECHECK_SEC (2 * 3600.0)   // kiểm tra ngầm lại mỗi 2 giờ trong lúc app đang mở

static NSString *FBQLicenseKey(void) { return [Defs() stringForKey:@"fbq.license.key"]; }
static NSString *FBQDeviceID(void) {
    return [UIDevice.currentDevice identifierForVendor].UUIDString ?: @"UNKNOWN-DEVICE";
}

// Ghi các giá trị config server trả về vào NSUserDefaults, để mọi hàm Cfg*() hiện có
// (CfgMin/CfgMax/CfgChance/CfgLimit/CfgFriendLimit/CfgGroupLimit/fbq.speed/fbq.hide/...)
// tự động dùng đúng giá trị khách đã chỉnh trên trang customer.html.
static void FBQApplyServerConfig(NSDictionary *c) {
    if (![c isKindOfClass:NSDictionary.class]) return;
    NSDictionary<NSString *, NSString *> *map = @{
        @"min": @"fbq.min", @"max": @"fbq.max", @"chance": @"fbq.chance", @"limit": @"fbq.limit",
        @"friendLimit": @"fbq.flimit", @"groupLimit": @"fbq.glimit", @"speed": @"fbq.speed",
        @"hideSponsored": @"fbq.hide", @"reelsWait": @"fbq.reelsWait",
        @"friendBtn": @"fbq.friendBtn", @"groupBtn": @"fbq.groupBtn",
    };
    for (NSString *serverKey in map) {
        id v = c[serverKey]; if (!v) continue;
        [Defs() setObject:v forKey:map[serverKey]];
    }
}

static BOOL FBQLicenseValidCached(void) {
    NSDate *checked = [Defs() objectForKey:@"fbq.license.checkedAt"];
    if (!checked || ![Defs() boolForKey:@"fbq.license.valid"]) return NO;
    NSDate *exp = [Defs() objectForKey:@"fbq.license.exp"];
    if (exp && [exp timeIntervalSinceNow] < 0) return NO;
    return YES;
}

static void FBQLicenseVerify(NSString *key, void (^done)(BOOL ok, NSString *reason)) {
    if (!key.length) { done(NO, @"Chưa nhập key"); return; }
    NSURL *url = [NSURL URLWithString:FBQ_LICENSE_ENDPOINT];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    NSDictionary *body = @{ @"key": key, @"device": FBQDeviceID() };
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err || !data) { done(NO, @"Không kết nối được máy chủ kiểm tra key."); return; }
            id j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![j isKindOfClass:NSDictionary.class] || ![j[@"ok"] boolValue]) {
                NSString *reason = [j isKindOfClass:NSDictionary.class] ? j[@"reason"] : nil;
                done(NO, reason ?: @"Key không hợp lệ."); return;
            }
            [Defs() setBool:YES forKey:@"fbq.license.valid"];
            [Defs() setObject:NSDate.date forKey:@"fbq.license.checkedAt"];
            [Defs() setObject:key forKey:@"fbq.license.key"];
            id exp = j[@"expiresAt"];
            if ([exp isKindOfClass:NSString.class]) {
                NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
                NSDate *d = [f dateFromString:exp];
                if (d) [Defs() setObject:d forKey:@"fbq.license.exp"];
            } else {
                [Defs() removeObjectForKey:@"fbq.license.exp"];
            }
            FBQApplyServerConfig(j[@"config"]);
            done(YES, nil);
        });
    }];
    [task resume];
}

static void FBQPromptLicense(UIButton *anchor, void (^onSuccess)(void)) {
    UIViewController *top = TopVC();
    if (!top) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FBQPromptLicense(anchor, onSuccess);
        });
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nhập key kích hoạt"
        message:[NSString stringWithFormat:@"Mã máy: %@", FBQDeviceID()] preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Key"; tf.text = FBQLicenseKey(); tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Sao chép mã máy" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIPasteboard.generalPasteboard.string = FBQDeviceID();
        FBQPromptLicense(anchor, onSuccess);
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xác nhận" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *s = wa; if (!s) return;
        NSString *k = [s.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        FBQLicenseVerify(k, ^(BOOL ok, NSString *reason) {
            if (ok) { onSuccess(); return; }
            UIAlertController *e = [UIAlertController alertControllerWithTitle:@"Không kích hoạt được"
                message:reason preferredStyle:UIAlertControllerStyleAlert];
            [e addAction:[UIAlertAction actionWithTitle:@"Thử lại" style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *y) { FBQPromptLicense(anchor, onSuccess); }]];
            [top presentViewController:e animated:YES completion:nil];
        });
    }]];
    [top presentViewController:a animated:YES completion:nil];
}

static BOOL FBQLicenseGate(void) { return FBQLicenseValidCached(); }

#pragma mark - Unified Auto Loop (Like + Comment + Home PYMK)

typedef NS_ENUM(NSInteger, FBUnifiedState) {
    FBUnifiedStateIdle = 0,
    FBUnifiedStateScanning,
    FBUnifiedStateWaitingComposer,
    FBUnifiedStateTypingComment,
    FBUnifiedStateSendingComment,
    FBUnifiedStateCooldown
};

static FBUnifiedState gUnifiedState = FBUnifiedStateIdle;
static BOOL gSendTapIssued = NO;
static NSInteger gComposerWaitTicks = 0;
static NSInteger gSendRetryTicks = 0;

static const NSInteger kFBQMaxComposerWaitTicks = 6;
static const NSInteger kFBQMaxSendRetryTicks = 5;
static const NSInteger kFBQMinReactionsForComment = 500;
static const NSInteger kFBQMinCommentsForComment = 30;
static const NSInteger kFBQMaxCommentsPerSession = 15;
static const NSInteger kFBQMaxHomeAddsPerSession = 20;

static NSMutableSet<NSString *> *gFBQLikedKeys = nil;
static NSMutableSet<NSString *> *gFBQCommentedKeys = nil;
static NSMutableSet<NSString *> *gFBQAddedHomeUIDs = nil;
static NSString *gFBQPendingKey = nil;
static BOOL gFBQPymkBurst = NO;                         // đang bấm liên tiếp các thẻ gợi ý
static __weak UIScrollView *gFBQPymkCarousel = nil;     // băng gợi ý (vuốt ngang) gần nhất
static NSInteger gFBQPymkSwipes = 0;
static BOOL gFBQPymkTapPending = NO;                    // đang thử bấm một thẻ
static int gFBQPymkStartStrategy = 0;                   // cách bấm đã thành công lần trước
static NSInteger gFBQPymkFails = 0;                     // số thẻ liên tiếp bấm không ăn

// Đăng bài tự động (vào trang cá nhân -> mở ô soạn -> gõ -> Đăng)
static BOOL gFBQPostBusy = NO;
static NSInteger gFBQPostStage = 0;
static NSInteger gFBQPostTicks = 0;      // số nhịp đã chờ ở bước hiện tại
static NSInteger gFBQPostScrolls = 0;
static NSInteger gFBQPostPresses = 0;     // số lần đã bấm Xong/Đăng
static __weak UIView *gFBQPostEntry = nil;   // nút mở màn soạn bài (để thử cách bấm khác nếu chưa mở)
static int gFBQPostEntryStrategy = 0;
static BOOL gFBQPostSentPost = NO;         // đã bấm "Đăng" (không bấm lần hai)
static NSInteger gFBQPostQuiet = 0;       // số nhịp liên tiếp không còn màn soạn bài
static NSString *gFBQPostText = nil;
static NSInteger gFBQCommentSessionCount = 0;
static NSInteger gFBQHomeAddSessionCount = 0;

static BOOL FBQUnifiedActive(void) {
    return [Defs() boolForKey:@"fbq.autoComment"] || [Defs() boolForKey:@"fbq.homePYMK"];
}

static void FBQResetCommentCounters(void) {
    gComposerWaitTicks = 0;
    gSendRetryTicks = 0;
}

static void FBQUnifiedReset(void) {
    gUnifiedState = FBUnifiedStateIdle;
    gSendTapIssued = NO;
    gFBQPendingKey = nil;
    gFBQPymkBurst = NO;
    gFBQPymkCarousel = nil;
    gFBQPymkSwipes = 0;
    gFBQPymkTapPending = NO;
    gFBQPymkFails = 0;
    FBQResetCommentCounters();
}

static UIView *FBQFindViewByID(UIView *root, NSString *targetID) {
    if (!root || !targetID.length || root.hidden || root.alpha < 0.01) return nil;
    if ([root.accessibilityIdentifier isEqualToString:targetID]) return root;
    for (UIView *sub in root.subviews) {
        UIView *found = FBQFindViewByID(sub, targetID);
        if (found) return found;
    }
    return nil;
}

static void FBQCollectViewsWithIDPrefix(UIView *root, NSString *prefix, NSMutableArray<UIView *> *out) {
    if (!root || !prefix.length || root.hidden || root.alpha < 0.01) return;
    if (root.accessibilityIdentifier && [root.accessibilityIdentifier hasPrefix:prefix]) {
        [out addObject:root];
    }
    for (UIView *sub in root.subviews) {
        FBQCollectViewsWithIDPrefix(sub, prefix, out);
    }
}

// "1,2K" / "1,2 N" (nghìn) / "3 Tr" / "1.234" -> số nguyên. Đơn vị phải đứng riêng (không dính chữ sau).
static NSInteger FBQParseVNCount(NSString *text) {
    if (!text.length) return 0;
    NSString *s = [Norm(text) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression
            regularExpressionWithPattern:@"^(\\d+(?:[.,]\\d+)*)\\s*(?:(nghìn|triệu|tr|k|n|m)(?!\\p{L}))?"
                                 options:0 error:nil];
    });
    NSTextCheckingResult *m = [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    if (!m) return 0;
    NSString *num = [s substringWithRange:[m rangeAtIndex:1]];
    NSRange ur = [m rangeAtIndex:2];
    NSString *unit = (ur.location != NSNotFound) ? [s substringWithRange:ur] : @"";
    if (!unit.length) {
        NSString *digits = [[num stringByReplacingOccurrencesOfString:@"." withString:@""]
                            stringByReplacingOccurrencesOfString:@"," withString:@""];
        return digits.integerValue;
    }
    double mul = ([unit isEqualToString:@"k"] || [unit isEqualToString:@"n"] || [unit isEqualToString:@"nghìn"])
                 ? 1000.0 : 1000000.0;
    NSString *dec = [num stringByReplacingOccurrencesOfString:@"," withString:@"."];
    return (NSInteger)(dec.doubleValue * mul + 0.5);
}

static void FBQPostCounts(UIView *cell, NSInteger *reactions, NSInteger *comments) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CollectStringsDeep(cell, texts, visited, 0);

    static NSRegularExpression *reR, *reO, *reC;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *num = @"(\\d[\\d.,]*\\s*(?:(?:nghìn|triệu|tr|k|n|m)(?!\\p{L}))?)";
        reR = [NSRegularExpression regularExpressionWithPattern:
               [num stringByAppendingString:@"\\s*(?:lượt thích|lượt bày tỏ|cảm xúc|reactions?|likes?)"]
                                                        options:0 error:nil];
        reO = [NSRegularExpression regularExpressionWithPattern:
               [[@"(?:và|and)\\s*" stringByAppendingString:num] stringByAppendingString:@"\\s*(?:người khác|others?)"]
                                                        options:0 error:nil];
        reC = [NSRegularExpression regularExpressionWithPattern:
               [num stringByAppendingString:@"\\s*(?:bình luận|comments?)"]
                                                        options:0 error:nil];
    });

    NSInteger r = 0, c = 0;
    for (NSString *t in texts) {
        NSString *n = Norm(t);
        NSRange full = NSMakeRange(0, n.length);
        for (NSRegularExpression *re in @[reR, reO]) {
            for (NSTextCheckingResult *m in [re matchesInString:n options:0 range:full]) {
                if (m.numberOfRanges < 2) continue;
                r = MAX(r, FBQParseVNCount([n substringWithRange:[m rangeAtIndex:1]]));
            }
        }
        for (NSTextCheckingResult *m in [reC matchesInString:n options:0 range:full]) {
            if (m.numberOfRanges < 2) continue;
            c = MAX(c, FBQParseVNCount([n substringWithRange:[m rangeAtIndex:1]]));
        }
    }
    if (reactions) *reactions = r;
    if (comments) *comments = c;
}

static NSString *FBQBuildPostKey(UIView *cell) {
    UIView *t = FBQFindViewByID(cell, @"cell-header-title");
    UIView *tm = FBQFindViewByID(cell, @"cell-header-timestamp");
    UIView *m = FBQFindViewByID(cell, @"message-text");
    return [NSString stringWithFormat:@"%@|%@|%@",
            t.accessibilityLabel ?: @"",
            tm.accessibilityLabel ?: @"",
            m.accessibilityLabel ?: @""];
}

static UIView *FBQAncestorWithID(UIView *v, NSString *ident, int maxUp) {
    UIView *c = v;
    for (int i = 0; c && i <= maxUp; i++, c = c.superview)
        if ([c.accessibilityIdentifier isEqualToString:ident]) return c;
    return nil;
}

static UIView *FBQAncestorWithIDPrefix(UIView *v, NSString *prefix, int maxUp) {
    UIView *c = v;
    for (int i = 0; c && i <= maxUp; i++, c = c.superview)
        if ([c.accessibilityIdentifier hasPrefix:prefix]) return c;
    return nil;
}

static NSInteger FBQMutualInContainer(UIView *container) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    CollectStringsDeep(container, texts, visited, 0);
    NSInteger best = 0;
    for (NSString *t in texts) best = MAX(best, ExtractMutualFromString(t));
    return best;
}

static BOOL FBQPymkStateChanged(UIView *v, NSString *before) {
    return v.window == nil || v.hidden || v.alpha < 0.05 ||
           ![before isEqualToString:(v.accessibilityLabel ?: @"")];
}

// Các cách bấm, từ nhẹ đến mạnh. Nút của Facebook (CK component) không phải lúc nào cũng nhận cách đầu.
static void FBQPymkFireStrategy(UIView *v, UIWindow *win, int st) {
    switch (st) {
        case 0:
            [v accessibilityActivate];
            break;
        case 1:
            if ([v isKindOfClass:UIControl.class])
                [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
            break;
        case 2: {   // gọi thẳng target-action của nút và các view cha là UIControl
            UIView *c = v;
            for (int i = 0; c && i < 5; i++, c = c.superview) {
                if (![c isKindOfClass:UIControl.class]) continue;
                UIControl *ctl = (UIControl *)c;
                for (id t in ctl.allTargets.allObjects) {
                    if ([t isKindOfClass:NSNull.class]) continue;
                    for (NSString *an in ([ctl actionsForTarget:t forControlEvent:UIControlEventTouchUpInside] ?: @[])) {
                        SEL sel = NSSelectorFromString(an);
                        if ([t respondsToSelector:sel]) ((void (*)(id, SEL, id))objc_msgSend)(t, sel, ctl);
                    }
                }
            }
            break;
        }
        case 3: {   // view nằm đúng điểm giữa nút (hit-test), thử activate nó và các view cha
            CGRect r = [v convertRect:v.bounds toView:win];
            UIView *c = [win hitTest:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)) withEvent:nil];
            for (int i = 0; c && i < 6; i++, c = c.superview) {
                if ([c accessibilityActivate]) break;
            }
            break;
        }
        default:    // gesture recognizer (tap) của view và view cha
            FBQActivateView(v);
            break;
    }
}

// Từ tiêu đề bài (cell-header-title) leo lên view bao cả bài viết.
static UIView *FBQPostCellForHeader(UIView *header, UIWindow *win) {
    UIView *unit = FBQAncestorWithID(header, @"feed-unit", 24);   // bài viết thật trên feed
    if (unit) return unit;
    UIView *cur = header.superview, *best = header.superview;
    for (int i = 0; cur && cur != win && i < 16; i++, cur = cur.superview) {
        CGRect r = [cur convertRect:cur.bounds toView:win];
        if (r.size.height > win.bounds.size.height * 2.0) break;
        if (r.size.width >= win.bounds.size.width * 0.9 && r.size.height >= 150) best = cur;
    }
    return best;
}

static UIView *FBQFindCommentButton(UIView *cell) {
    UIView *v = FBQFindViewByID(cell, @"cell-ufi-comment-button");
    if (v) return v;
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(cell, all);
    for (UIView *c in all) {
        if (!(c.isAccessibilityElement || [c isKindOfClass:UIControl.class])) continue;
        NSString *aid = Norm(c.accessibilityIdentifier);
        NSString *l = Norm(c.accessibilityLabel);
        if ([aid containsString:@"composer"]) continue;
        if ([aid containsString:@"comment"] && [aid containsString:@"button"]) return c;
        if ([l hasPrefix:Norm(@"bình luận")] || [l hasPrefix:@"comment"]) return c;
    }
    return nil;
}

static UIView *FBQFindSendCommentButton(UIView *root) {
    UIView *btn = FBQFindViewByID(root, @"comment-composer-confirm-button");
    if (btn && !btn.hidden && btn.alpha > 0.1) return btn;

    for (NSString *aid in @[@"comment-composer-send-button", @"send-button", @"post-comment-button"]) {
        UIView *v = FBQFindViewByID(root, aid);
        if (v && !v.hidden && v.alpha > 0.1) return v;
    }

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        UIView *cur = stack.lastObject;
        [stack removeLastObject];
        if ([cur isKindOfClass:UIControl.class] || cur.isAccessibilityElement) {
            NSString *raw = cur.accessibilityLabel ?: @"";
            NSString *lbl = [[raw lowercaseString]
                             stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([lbl isEqualToString:@"đăng"] || [lbl isEqualToString:@"gửi"] || [lbl isEqualToString:@"send"]) {
                if (!cur.hidden && cur.alpha > 0.1) return cur;
            }
        }
        for (UIView *sub in cur.subviews) [stack addObject:sub];
    }
    return nil;
}

// Lấy first responder thật của app (không phụ thuộc cây view / window nào)
@interface UIResponder (FBQFirst)
- (void)fbq_grabFirst:(id)sender;
@end
static __weak UIResponder *gFBQFirstResponder = nil;
@implementation UIResponder (FBQFirst)
- (void)fbq_grabFirst:(id)sender { gFBQFirstResponder = self; }
@end

static UIResponder *FBQCurrentFirstResponder(void) {
    gFBQFirstResponder = nil;
    [UIApplication.sharedApplication sendAction:@selector(fbq_grabFirst:) to:nil from:nil forEvent:nil];
    return gFBQFirstResponder;
}

// Mọi window của app (trên cùng trước), bỏ window bàn phím
static NSArray<UIWindow *> *FBQAllWindows(void) {
    NSMutableArray<UIWindow *> *a = [NSMutableArray array];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSString *cn = NSStringFromClass(w.class);
            if ([cn containsString:@"Keyboard"] || [cn containsString:@"TextEffects"]) continue;
            [a addObject:w];
        }
    }
    return [[a reverseObjectEnumerator] allObjects];
}

static UIView *FBQFindViewByIDAnyWindow(NSString *ident) {
    for (UIWindow *w in FBQAllWindows()) {
        UIView *v = FBQFindViewByID(w, ident);
        if (v) return v;
    }
    return nil;
}

// Tab ở thanh dưới cùng, không dùng ID viết cứng:
// 1) ID đã tự lưu từ lần trước (nếu còn trên màn hình) 2) theo nhãn 3) theo vị trí (hồ sơ = ngoài cùng bên phải, trang chủ = ngoài cùng bên trái)
static UIView *FBQFindTabItem(NSArray<UIView *> *all, BOOL profile) {
    NSString *cacheKey = profile ? @"fbq.profileTabID" : @"fbq.homeTabID";
    NSMutableArray<UIView *> *tabs = [NSMutableArray array];
    for (UIView *v in all) {
        if (![v.accessibilityIdentifier hasPrefix:@"tab-bar-item-"] || !v.window || v.hidden) continue;
        if (![NSStringFromClass(v.class) containsString:@"TabBarItem"]) continue;
        [tabs addObject:v];
    }
    if (!tabs.count) return nil;

    NSString *cached = [Defs() stringForKey:cacheKey];
    if (cached.length) {
        for (UIView *v in tabs) if ([v.accessibilityIdentifier isEqualToString:cached]) return v;
    }
    NSArray<NSString *> *keys = profile ? @[@"trang cá nhân", @"profile"] : @[@"trang chủ", @"home"];
    for (UIView *v in tabs) {
        NSString *l = Norm(v.accessibilityLabel);
        for (NSString *k in keys) {
            if (![l containsString:Norm(k)]) continue;
            [Defs() setObject:v.accessibilityIdentifier forKey:cacheKey];   // chỉ lưu khi khớp nhãn
            return v;
        }
    }
    UIView *pick = nil;
    CGFloat best = profile ? -CGFLOAT_MAX : CGFLOAT_MAX;
    for (UIView *v in tabs) {
        CGFloat x = [v convertRect:v.bounds toView:v.window].origin.x;
        if (profile ? (x > best) : (x < best)) { best = x; pick = v; }
    }
    return pick;
}

static UIView *FBQFindSendButtonAnyWindow(void) {
    for (UIWindow *w in FBQAllWindows()) {
        UIView *v = FBQFindSendCommentButton(w);
        if (v) return v;
    }
    return nil;
}

// Bấm vào ô bình luận và ép view nhập liệu bên trong thành first responder
static BOOL FBQFocusComposer(void) {
    UIView *area = FBQFindViewByIDAnyWindow(@"comment-composer-text-area");
    if (!area) return NO;
    FBQActivateView(area);
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(area, all);
    for (UIView *v in all) {
        BOOL input = [v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class] ||
                     [v conformsToProtocol:@protocol(UIKeyInput)];
        if (input && v.canBecomeFirstResponder && [v becomeFirstResponder]) break;
    }
    return YES;
}

static NSString *gFBQTypeInfo = @"";

static void FBQTypeCommentText(NSString *text, void (^completion)(BOOL ok)) {
    UIResponder *fr = FBQCurrentFirstResponder();
    if (!fr) {
        FBQFocusComposer();
        fr = FBQCurrentFirstResponder();
    }
    gFBQTypeInfo = fr ? NSStringFromClass(fr.class) : @"không có ô nhập đang focus";
    if ([fr conformsToProtocol:@protocol(UIKeyInput)]) {
        id<UIKeyInput> ki = (id<UIKeyInput>)fr;
        [ki insertText:text];
        if (completion) completion(YES);
        return;
    }
    if (fr && text.length) {
        UIPasteboard.generalPasteboard.string = text;
        if ([fr respondsToSelector:@selector(paste:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(fr, @selector(paste:), nil);
            if (completion) completion(YES);
            return;
        }
    }
    if (completion) completion(NO);
}

static void FBQScrollFeedOnce(UIWindow *win) {
    UIScrollView *sv = (UIScrollView *)FBQFindViewByID(win, @"feed-table");
    if (![sv isKindOfClass:UIScrollView.class]) sv = BestScrollView(win);
    if (!sv || sv.isTracking || sv.isDragging || sv.isDecelerating) return;
    CGFloat h = sv.bounds.size.height;
    CGFloat maxY = sv.contentSize.height + sv.adjustedContentInset.bottom - h;
    CGFloat step = sv.isPagingEnabled ? h : (250.0 + arc4random_uniform(110));
    CGFloat nextY = MIN(maxY, sv.contentOffset.y + step);
    if (nextY <= sv.contentOffset.y + 1) return;
    [UIView animateWithDuration:0.5 animations:^{
        sv.contentOffset = CGPointMake(sv.contentOffset.x, nextY);
    }];
}

static void FBQExitCommentAndScroll(UIWindow *win) {
    if (!win) return;
    UIView *backBtn = FBQFindViewByID(win, @"back-button");
    if (backBtn) FBQActivateView(backBtn);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *cur = HostWindow() ?: win;
        FBQScrollFeedOnce(cur);
    });
}

#pragma mark - Controller (khai báo sớm)

@interface FBQController : NSObject
@property (nonatomic) BOOL running, likeMode, speedTouched, batchFriendRunning, batchGroupRunning;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) NSInteger batchFriendRemaining, batchFriendScrollTries;
@property (nonatomic) NSInteger batchGroupRemaining, batchGroupScrollTries;
@property (nonatomic) CFTimeInterval lastScroll;
@property (nonatomic, strong) NSMutableSet<NSString *> *triedFriendKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *triedGroupKeys;
@property (nonatomic, strong) UIButton *button, *friendButton, *groupButton;
+ (instancetype)shared;
- (void)install;
- (void)toast:(NSString *)text;
@end

static void FBQLicenseStartBackgroundRecheck(FBQController *owner) {
    [NSTimer scheduledTimerWithTimeInterval:FBQ_LICENSE_RECHECK_SEC repeats:YES block:^(NSTimer *t) {
        NSString *key = FBQLicenseKey();
        if (!key.length) return;
        FBQLicenseVerify(key, ^(BOOL ok, NSString *reason) {
            if (!ok && ![reason isEqualToString:@"Không kết nối được máy chủ kiểm tra key."]) {
                owner.running = NO;
                [Defs() setBool:NO forKey:@"fbq.license.valid"];
                [owner toast:@"Key đã bị khoá hoặc hết hạn. Mở menu để nhập lại."];
            }
        });
    }];
}

#pragma mark - Chống dò / dịch ngược lúc chạy (chỉ gây khó, không chặn tuyệt đối)

static void FBQDenyDebugger(void) {
    void *h = dlopen("/usr/lib/system/libsystem_kernel.dylib", RTLD_NOW);
    if (!h) return;
    typedef int (*ptrace_t)(int, pid_t, caddr_t, int);
    ptrace_t ptrace_fn = (ptrace_t)dlsym(h, "ptrace");
    if (ptrace_fn) ptrace_fn(31 /* PT_DENY_ATTACH */, 0, 0, 0);
    dlclose(h);
}
static BOOL FBQIsBeingTraced(void) {
    struct kinfo_proc info; size_t size = sizeof(info);
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) return NO;
    return (info.kp_proc.p_flag & P_TRACED) != 0;
}
static void FBQStartAntiDebugWatch(FBQController *owner) {
    [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *t) {
        if (FBQIsBeingTraced()) { owner.running = NO; exit(0); }
    }];
}

#pragma mark - Controller



@implementation FBQController

+ (instancetype)shared {
    static FBQController *c; static dispatch_once_t t;
    dispatch_once(&t, ^{ c = [FBQController new]; });
    return c;
}

- (void)install {
    FBQDenyDebugger();
    [Defs() registerDefaults:@{ @"fbq.min": @4.0, @"fbq.max": @9.0, @"fbq.chance": @35.0, @"fbq.limit": @40,
                                @"fbq.hide": @NO, @"fbq.friendBtn": @NO, @"fbq.groupBtn": @NO,
                                @"fbq.glimit": @10, @"fbq.flimit": @15, @"fbq.reelsWait": @YES, @"fbq.speed": @1.0,
                                @"fbq.autoComment": @NO, @"fbq.homePYMK": @NO,
                                @"fbq.commentText": @"Hay quá|Cảm ơn bạn đã chia sẻ|Bài viết hữu ích",
                                @"fbq.postText": @"" }];
    void (^startReal)(void) = ^{
        [self reallyInstall];
        if (gFBQIsolateInfo.length) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self toast:gFBQIsolateInfo];
            });
        }
        FBQLicenseStartBackgroundRecheck(self);
        FBQStartAntiDebugWatch(self);
    };
    if (FBQLicenseValidCached()) {
        startReal();
        FBQLicenseVerify(FBQLicenseKey(), ^(BOOL ok, NSString *reason) {
            if (!ok) [self toast:@"Key đã bị khoá hoặc hết hạn. Mở menu để nhập lại."];
        });
    } else {
        FBQPromptLicense(self.button, startReal);
    }
}

- (void)reallyInstall {
    FBQInstallURLSniffer();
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

    [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        if (![Defs() boolForKey:@"fbq.hide"]) return;
        UIWindow *w = HostWindow(); if (!w) return;
        HideSponsored(w, YES);
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSMutableDictionary *st = FBQLoadState();
        if ([st[@"crashRevert"] boolValue]) {
            [st removeObjectForKey:@"crashRevert"];
            FBQSaveState(st);
            [self toast:@"Profile bị lỗi lúc mở → đã quay về default"];
            return;
        }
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
    [b addTarget:self action:@selector(promptJoinGroupsBatch) forControlEvents:UIControlEventTouchUpInside];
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
    FBQUnifiedReset();
    if (running) {
        gFBQCommentSessionCount = 0;
        gFBQHomeAddSessionCount = 0;
        [self scheduleNext];
    }
}

- (void)onTap {
    if (!FBQLicenseGate()) { [self toast:@"Cần kích hoạt key trước"]; return; }
    self.running = !self.running;
}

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
    self.batchGroupRunning = NO;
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
    [self addToggle:@"Tự bình luận (bài ≥500 tim, ≥30 bình luận)" key:@"fbq.autoComment" to:a];
    [self addToggle:@"Tự kết bạn gợi ý (Trang chủ / tab Bạn bè)" key:@"fbq.homePYMK" to:a];
    [a addAction:[UIAlertAction actionWithTitle:@"Nội dung bình luận…"
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self showCommentTexts]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đăng bài ngay (vào trang cá nhân)"
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self startAutoPost]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Nội dung bài đăng…"
                                          style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self showPostTexts]; }]];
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
    [a addAction:[UIAlertAction actionWithTitle:@"Lấy ID nhóm đang hiển thị…" style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self scanGroupIDs];
        });
    }]];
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

- (void)scanGroupIDs {
    UIWindow *w = HostWindow(); if (!w) return;
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(w, all);
    if (!gFBQGroupIDs) gFBQGroupIDs = [NSMutableDictionary dictionary];

    NSInteger rows = 0;
    for (UIView *v in all) {
        if (![v.accessibilityIdentifier isEqualToString:@"your-groups-row-component"]) continue;
        rows++;
        NSString *name = [[FBQGroupNameInRow(v) componentsSeparatedByString:@", Cập nhật"] firstObject];
        if (!name.length) continue;
        NSMutableArray<NSString *> *ids = [NSMutableArray array], *best = [NSMutableArray array];
        NSMutableString *log = [NSMutableString string];
        FBQHarvestRowModel(v, log, ids, best);
        NSArray<NSString *> *use = best.count ? best : ids;
        if (use.count) gFBQGroupIDs[name] = use;
        else if (!gFBQGroupIDs[name]) gFBQGroupIDs[name] = @[];
    }
    if (!rows) { [self toast:@"Không thấy dòng nhóm. Vào Nhóm → Nhóm của bạn"]; return; }

    NSMutableString *res = [NSMutableString string];
    NSInteger found = 0;
    for (NSString *k in [gFBQGroupIDs.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray<NSString *> *ids = gFBQGroupIDs[k];
        if (ids.count) found++;
        [res appendFormat:@"%@: %@\n", k, ids.count ? [ids componentsJoinedByString:@", "] : @"(không thấy)"];
    }
    UIPasteboard.generalPasteboard.string = res;

    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"ID nhóm (%ld/%lu có ID)", (long)found, (unsigned long)gFBQGroupIDs.count]
                         message:[res stringByAppendingString:@"\nĐã sao chép vào clipboard."]
                  preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá danh sách" style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) { gFBQGroupIDs = nil; }]];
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
        NSInteger lim = MIN((NSInteger)500, MAX((NSInteger)0, s.textFields[3].text.integerValue));
        NSInteger fl = MIN((NSInteger)200, MAX((NSInteger)0, s.textFields[4].text.integerValue));
        NSInteger gl = MIN((NSInteger)200, MAX((NSInteger)0, s.textFields[5].text.integerValue));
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
    if (!FBQLicenseGate()) { [self toast:@"Cần kích hoạt key trước"]; return; }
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
        if ([p isEqualToString:cur] || [p isEqualToString:@"default"]) continue;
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
    // Đang bình luận dở (mở composer/gõ/gửi) -> nhịp 1s để máy trạng thái chạy kịp
    BOOL busy = FBQUnifiedActive() && gUnifiedState != FBUnifiedStateIdle && gUnifiedState != FBUnifiedStateScanning;
    NSTimeInterval d = gFBQPymkBurst ? (1.3 + Rand01() * 0.9)
                     : (busy ? 1.0 : (reels ? 0.4 : CfgMin() + (CfgMax() - CfgMin()) * Rand01()));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.running || gen != self.generation) return;
        if (FBQUnifiedActive()) {
            [self unifiedTick:reels];
        } else {
            if (gUnifiedState != FBUnifiedStateIdle) FBQUnifiedReset();
            [self tickReels:reels];
        }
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

#pragma mark Kết bạn hàng loạt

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
    if (!FBQLicenseGate()) { self.batchFriendRunning = NO; [self toast:@"Cần kích hoạt key trước"]; return; }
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

#pragma mark Tham gia nhóm hàng loạt

- (void)promptJoinGroupsBatch {
    if (self.batchGroupRunning) {
        self.batchGroupRunning = NO;
        [self toast:@"Đã dừng tự tham gia nhóm"];
        return;
    }
    NSInteger leftDaily = CfgGroupLimit() - GroupsToday();
    if (leftDaily <= 0) {
        [self toast:[NSString stringWithFormat:@"Đã đủ giới hạn %ld/ngày", (long)CfgGroupLimit()]];
        return;
    }

    UIAlertController *a = [UIAlertController
        alertControllerWithTitle:@"Tham gia nhóm hàng loạt"
                       message:[NSString stringWithFormat:@"Tự bấm \"Tham gia\" từ trên xuống và cuộn tìm thêm.\nCòn lại hôm nay: %ld/%ld",
                                (long)leftDaily, (long)CfgGroupLimit()]
                preferredStyle:UIAlertControllerStyleAlert];

    NSInteger defCount = MIN((NSInteger)5, leftDaily);
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Nhập số nhóm muốn tham gia (vd: 5)";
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
        self.batchGroupRunning = YES;
        self.batchGroupRemaining = MIN(want, leftDaily);
        self.batchGroupScrollTries = 0;
        self.triedGroupKeys = [NSMutableSet set];
        [self stepBatchJoinGroups];
    }]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (NSString *)candidateKeyForGroupButton:(UIView *)btn win:(UIWindow *)win {
    NSString *uid = FBQuickExtractGroupUIDFromView(btn);
    if (uid.length) return [NSString stringWithFormat:@"uid|%@", uid];
    NSString *title = GroupTitleForJoinButton(btn, win);
    if (title.length) return [NSString stringWithFormat:@"grp|%@", Norm(title)];
    CGRect r = [btn convertRect:btn.bounds toView:win];
    return [NSString stringWithFormat:@"%@|%.0f|%.0f", btn.accessibilityLabel ?: @"", r.origin.x, r.origin.y];
}

// Nhóm có câu hỏi xét duyệt: FB mở màn Bloks (có nút "Đóng" và "Gửi") đè lên feed.
// Không trả lời, không bấm "Gửi": chỉ bấm "Đóng" rồi đi tiếp nhóm sau.
- (BOOL)dismissGroupQuestionnaire:(NSArray<UIView *> *)all {
    // Bước 2: hộp xác nhận "Thoát mà không trả lời?" -> chọn "Thoát" (vẫn không trả lời)
    UIView *exitBtn = nil;
    BOOL exitAlert = NO;
    for (UIView *v in all) {
        NSString *l = Norm(v.accessibilityLabel);
        if (!l.length) continue;
        if ([l hasPrefix:Norm(@"thoát mà không trả lời")]) exitAlert = YES;
        if (!exitBtn && v.isAccessibilityElement && [l isEqualToString:Norm(@"thoát")] &&
            [NSStringFromClass(v.class) containsString:@"AlertController"]) exitBtn = v;
    }
    if (exitAlert) {
        BOOL done = NO;
        UIViewController *top = TopVC();
        while (top.presentedViewController) top = top.presentedViewController;
        if ([top isKindOfClass:UIAlertController.class]) {
            UIAlertController *ac = (UIAlertController *)top;
            for (UIAlertAction *act in ac.actions) {
                if (![Norm(act.title) isEqualToString:Norm(@"thoát")]) continue;
                void (^handler)(UIAlertAction *) = [act valueForKey:@"handler"];
                if (handler) handler(act);
                [ac dismissViewControllerAnimated:YES completion:nil];
                done = YES;
                break;
            }
        }
        if (!done && exitBtn) { FBQActivateView(exitBtn); done = YES; }
        if (done) { [self toast:@"Thoát, không trả lời câu hỏi nhóm"]; return YES; }
    }

    UIView *closeBtn = nil, *sendBtn = nil;
    BOOL bloks = NO, looksLikeQuestions = NO;
    for (UIView *v in all) {
        if ([NSStringFromClass(v.class) hasPrefix:@"BKBloks"]) bloks = YES;
        NSString *l = Norm(v.accessibilityLabel);
        if (!l.length) continue;
        if ([l containsString:Norm(@"quy tắc nhóm")] || [l containsString:Norm(@"câu hỏi")] ||
            [l containsString:Norm(@"tôi đồng ý")] || [l containsString:@"group rules"])
            looksLikeQuestions = YES;
        if (!v.isAccessibilityElement) continue;
        if (!closeBtn && ([l isEqualToString:Norm(@"đóng")] || [l isEqualToString:@"close"])) closeBtn = v;
        if (!sendBtn && ([l isEqualToString:Norm(@"gửi")] || [l isEqualToString:@"submit"] || [l isEqualToString:@"send"])) sendBtn = v;
    }
    if (!(bloks && looksLikeQuestions && closeBtn && sendBtn)) return NO;
    FBQActivateView(closeBtn);
    [self toast:@"Nhóm có câu hỏi xét duyệt, bỏ qua"];
    return YES;
}

- (void)stepBatchJoinGroups {
    if (!FBQLicenseGate()) { self.batchGroupRunning = NO; [self toast:@"Cần kích hoạt key trước"]; return; }
    if (!self.batchGroupRunning) return;
    if (self.batchGroupRemaining <= 0 || GroupsToday() >= CfgGroupLimit()) {
        self.batchGroupRunning = NO;
        [self toast:[NSString stringWithFormat:@"Hoàn tất nhóm! Hôm nay: %ld/%ld", (long)GroupsToday(), (long)CfgGroupLimit()]];
        return;
    }

    UIWindow *win = HostWindow();
    if (!win) { self.batchGroupRunning = NO; return; }

    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);

    if ([self dismissGroupQuestionnaire:all]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self stepBatchJoinGroups];
        });
        return;
    }

    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(100, 0, 60, 0));
    UIView *best = nil;
    CGFloat bestY = CGFLOAT_MAX;
    NSString *bestKey = nil;
    NSString *bestUID = nil;

    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!IsJoinGroupLabel(v.accessibilityLabel)) continue;

        CGRect r = [v convertRect:v.bounds toView:win];
        if (r.size.width < 30 || r.size.height < 18) continue;
        CGPoint c = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
        if (!CGRectContainsPoint(zone, c)) continue;

        NSString *uid = FBQuickExtractGroupUIDFromView(v);
        if (uid.length && FBQuickHasJoinedGroupUID(uid)) continue;

        NSString *key = [self candidateKeyForGroupButton:v win:win];
        if ([self.triedGroupKeys containsObject:key]) continue;

        if (c.y < bestY) {
            bestY = c.y;
            best = v;
            bestKey = key;
            bestUID = uid;
        }
    }

    if (!best) {
        UIScrollView *sv = BestScrollView(win);
        CGFloat maxY = sv ? (sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.size.height) : 0;
        if (sv && self.batchGroupScrollTries < 12 && sv.contentOffset.y < maxY - 2) {
            self.batchGroupScrollTries++;
            CGFloat nextY = MIN(sv.contentOffset.y + sv.bounds.size.height * 0.75, maxY);
            [UIView animateWithDuration:0.45 animations:^{
                sv.contentOffset = CGPointMake(sv.contentOffset.x, nextY);
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self stepBatchJoinGroups];
            });
        } else {
            self.batchGroupRunning = NO;
            [self toast:[NSString stringWithFormat:@"Hết nút Tham gia (còn thiếu %ld)", (long)self.batchGroupRemaining]];
        }
        return;
    }

    self.batchGroupScrollTries = 0;
    [self.triedGroupKeys addObject:bestKey];

    NSString *before = best.accessibilityLabel ?: @"";
    BOOL ok = FBQActivateView(best);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.batchGroupRunning) return;
        BOOL changed = best.window == nil || best.hidden ||
                       ![before isEqualToString:best.accessibilityLabel ?: @""];
        if (changed) {
            BumpGroups();
            if (bestUID.length) FBQuickSaveJoinedGroupUID(bestUID);
            self.batchGroupRemaining--;
            [self toast:[NSString stringWithFormat:@"Đã tham gia • Còn %ld (%ld/%ld)",
                         (long)self.batchGroupRemaining, (long)GroupsToday(), (long)CfgGroupLimit()]];
        } else {
            NSLog(@"[FBQ] group join activate=%d changed=0 label=%@ key=%@", ok, before, bestKey);
        }
        double delay = 1.0 + Rand01() * 1.1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self stepBatchJoinGroups];
        });
    });
}

#pragma mark Like

- (void)tryLike {
    if (!FBQLicenseGate()) { self.running = NO; return; }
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

#pragma mark Đăng bài tự động

- (void)showPostTexts {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nội dung bài đăng"
                                                               message:@"Nhiều nội dung thì ngăn cách bằng dấu |, mỗi lần đăng chọn ngẫu nhiên một nội dung."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [Defs() stringForKey:@"fbq.postText"];
        tf.placeholder = @"Nội dung 1|Nội dung 2";
    }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *s = wa; if (!s) return;
        [Defs() setObject:(s.textFields.firstObject.text ?: @"") forKey:@"fbq.postText"];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (NSArray<UIView *> *)postAllViews {
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    for (UIWindow *w in FBQAllWindows()) CollectViews(w, all);
    return all;
}

// View đang nằm trên màn hình, có nhãn chứa một trong các cụm
- (UIView *)postFindLabelContaining:(NSArray<NSString *> *)needles in:(NSArray<UIView *> *)all {
    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!(v.isAccessibilityElement || [v isKindOfClass:UIControl.class])) continue;
        NSString *l = Norm(v.accessibilityLabel);
        if (!l.length || !v.window) continue;
        CGRect r = [v convertRect:v.bounds toView:v.window];
        if (r.size.width < 20 || r.size.height < 14 || !CGRectIntersectsRect(r, v.window.bounds)) continue;
        for (NSString *n in needles) if ([l containsString:Norm(n)]) return v;
    }
    return nil;
}

- (UIView *)postFindLabelEqual:(NSArray<NSString *> *)names in:(NSArray<UIView *> *)all {
    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!(v.isAccessibilityElement || [v isKindOfClass:UIControl.class])) continue;
        NSString *l = Norm(v.accessibilityLabel);
        if (!l.length || !v.window || v.hidden || v.alpha < 0.1) continue;
        for (NSString *n in names) if ([l isEqualToString:Norm(n)]) return v;
    }
    return nil;
}

- (void)postFail:(NSString *)why {
    NSInteger st = gFBQPostStage;
    gFBQPostBusy = NO;
    gFBQPostStage = 0;
    [self toast:[NSString stringWithFormat:@"Đăng bài dừng ở bước %ld: %@", (long)st, why]];
}

- (void)postNext:(NSInteger)stage {
    if (stage != gFBQPostStage) { gFBQPostStage = stage; gFBQPostTicks = 0; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self postStep];
    });
}

- (void)startAutoPost {
    if (gFBQPostBusy) { [self toast:@"Đang đăng bài…"]; return; }
    if (!FBQLicenseGate()) { [self toast:@"Cần kích hoạt key trước"]; return; }
    NSMutableArray<NSString *> *pool = [NSMutableArray array];
    for (NSString *p in [([Defs() stringForKey:@"fbq.postText"] ?: @"") componentsSeparatedByString:@"|"]) {
        NSString *t = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [pool addObject:t];
    }
    if (!pool.count) { [self toast:@"Chưa có nội dung bài đăng (menu > Nội dung bài đăng…)"]; return; }
    gFBQPostText = pool[arc4random_uniform((uint32_t)pool.count)];
    self.running = NO;                       // dừng vòng lặp chính để khỏi cuộn lung tung
    gFBQPostBusy = YES;
    gFBQPostScrolls = 0;
    gFBQPostPresses = 0;
    gFBQPostEntry = nil;
    gFBQPostEntryStrategy = 0;
    gFBQPostSentPost = NO;
    gFBQPostQuiet = 0;
    gFBQPostStage = 0;
    [self toast:@"Bắt đầu đăng bài…"];
    [self postNext:1];
}

- (void)postStep {
    if (!gFBQPostBusy) return;
    gFBQPostTicks++;
    UIWindow *win = HostWindow();
    if (!win) { [self postFail:@"không có cửa sổ chính"]; return; }
    NSArray<UIView *> *all = [self postAllViews];
    BOOL composerOpen = FBQFindViewByIDAnyWindow(@"composer-view") != nil;

    // Đã ở màn soạn bài (dù vào bằng đường nào) thì nhảy thẳng tới bước gõ
    if (composerOpen && gFBQPostStage < 3) { [self postNext:3]; return; }

    switch (gFBQPostStage) {
        case 1: {   // vào trang cá nhân của mình
            UIView *tab = FBQFindTabItem(all, YES);
            BOOL tabSelected = tab && (tab.accessibilityTraits & UIAccessibilityTraitSelected);
            if (tabSelected || [self postFindLabelContaining:@[@"chỉnh sửa trang cá nhân", @"edit profile"] in:all]) {
                [self postNext:2];
                return;
            }
            if (!tab) { [self postFail:@"không thấy thanh tab dưới cùng"]; return; }
            if (gFBQPostTicks > 12) { [self postFail:@"không vào được trang cá nhân"]; return; }
            if (gFBQPostTicks % 4 == 1) FBQActivateView(tab);
            [self postNext:1];
            return;
        }
        case 2: {   // ô "Bạn đang nghĩ gì?" trên trang cá nhân (feed-inline-composer-button)
            UIView *entry = FBQFindViewByIDAnyWindow(@"feed-inline-composer-button");
            if (!entry) entry = FBQFindViewByIDAnyWindow(@"inline-composer-create-post");
            if (!entry) entry = [self postFindLabelContaining:@[@"bạn đang nghĩ gì", @"đang nghĩ gì", @"what's on your mind", @"tạo bài viết"] in:all];
            if (entry && entry.window) {
                CGRect r = [entry convertRect:entry.bounds toView:entry.window];
                if (CGRectIntersectsRect(r, UIEdgeInsetsInsetRect(entry.window.bounds, UIEdgeInsetsMake(80, 0, 60, 0)))) {
                    gFBQPostEntry = entry;
                    gFBQPostEntryStrategy = 0;
                    FBQPymkFireStrategy(entry, entry.window, 0);
                    [self postNext:3];
                    return;
                }
            }
            UIScrollView *sv = BestScrollView(win);
            CGFloat maxY = sv ? (sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.size.height) : 0;
            if (sv && gFBQPostScrolls < 3 && sv.contentOffset.y < maxY - 2) {
                gFBQPostScrolls++;
                CGFloat nextY = MIN(maxY, sv.contentOffset.y + 260);
                [UIView animateWithDuration:0.4 animations:^{ sv.contentOffset = CGPointMake(sv.contentOffset.x, nextY); }];
                [self postNext:2];
                return;
            }
            [self toast:@"Không thấy ô soạn bài trên trang cá nhân, thử nút Tạo ở Trang chủ"];
            [self postNext:6];
            return;
        }
        case 6: {   // đường dự phòng: Trang chủ > nút "Tạo"
            UIView *create = FBQFindViewByIDAnyWindow(@"trep-composer-button");
            if (create) { FBQActivateView(create); [self postNext:7]; return; }
            UIView *tab = FBQFindTabItem(all, NO);
            if (!tab || gFBQPostTicks > 10) { [self postFail:@"không thấy nút Tạo ở Trang chủ"]; return; }
            if (gFBQPostTicks % 4 == 1) FBQActivateView(tab);
            [self postNext:6];
            return;
        }
        case 7: {   // chọn "Bài viết" trong menu Tạo
            UIView *item = [self postFindLabelEqual:@[@"bài viết", @"post", @"tạo bài viết"] in:all];
            if (item) { FBQActivateView(item); [self postNext:3]; return; }
            if (gFBQPostTicks > 8) { [self postFail:@"không thấy mục \"Bài viết\" trong menu Tạo"]; return; }
            [self postNext:7];
            return;
        }
        case 3: {   // màn soạn bài: focus ô composer-text-view và gõ
            UIView *tv = FBQFindViewByIDAnyWindow(@"composer-text-view");
            if (!tv) {
                // chưa mở được màn soạn bài: sau mỗi 3 nhịp thử cách bấm mạnh hơn trên nút mở
                UIView *entry = gFBQPostEntry;
                if (entry && entry.window && !composerOpen && gFBQPostTicks % 3 == 0 && gFBQPostEntryStrategy < 4) {
                    gFBQPostEntryStrategy++;
                    FBQPymkFireStrategy(entry, entry.window, gFBQPostEntryStrategy);
                }
                if (gFBQPostTicks > 14) { [self postFail:@"không mở được màn soạn bài (composer-text-view)"]; return; }
                [self postNext:3];
                return;
            }
            UIResponder *fr = FBQCurrentFirstResponder();
            if (fr != tv) {
                [tv becomeFirstResponder];
                fr = FBQCurrentFirstResponder();
            }
            if (!fr) fr = tv;
            if ([fr conformsToProtocol:@protocol(UIKeyInput)]) {
                [(id<UIKeyInput>)fr insertText:gFBQPostText];
                gFBQPostPresses = 0;
                [self postNext:4];
                return;
            }
            if (gFBQPostTicks > 6) { [self postFail:@"ô nhập không nhận chữ (không phải UIKeyInput)"]; return; }
            [self postNext:3];
            return;
        }
        case 4: {   // màn soạn bài: bấm "Tiếp" (hoặc "Đăng") ở thanh dưới
            UIView *btn = [self postFindLabelEqual:@[@"đăng", @"post", @"tiếp", @"next"] in:all];
            if (!btn) btn = FBQFindViewByIDAnyWindow(@"composer-post-button");
            if (!btn) btn = FBQFindViewByIDAnyWindow(@"composer-right-button");
            if (btn) {
                NSString *l = Norm(btn.accessibilityLabel);
                if ([l isEqualToString:Norm(@"đăng")] || [l isEqualToString:@"post"]) gFBQPostSentPost = YES;
                FBQActivateView(btn);
                gFBQPostPresses++;
                gFBQPostQuiet = 0;
                gFBQPostTicks = 0;
                [self postNext:5];
                return;
            }
            if (gFBQPostTicks > 8) { [self postFail:@"không thấy nút Tiếp/Đăng (composer-post-button)"]; return; }
            [self postNext:4];
            return;
        }
        case 5: {   // đi qua: xem lại đối tượng > chọn đối tượng > xem trước > Đăng
            BOOL previewOpen = NO, hasReview = NO, hasWho = NO;
            for (UIView *v in all) {
                if ([NSStringFromClass(v.class) containsString:@"ComposerPostPreview"]) previewOpen = YES;
                NSString *l = Norm(v.accessibilityLabel);
                if (!l.length) continue;
                if ([l isEqualToString:Norm(@"xem lại đối tượng")]) hasReview = YES;
                if ([l hasPrefix:Norm(@"ai có thể nhìn thấy bài viết")]) hasWho = YES;
            }
            BOOL screenOpen = composerOpen || previewOpen || hasReview || hasWho;
            if (!screenOpen) {
                if (++gFBQPostQuiet < 2) { [self postNext:5]; return; }   // chờ thêm một nhịp cho chắc
                gFBQPostBusy = NO;
                gFBQPostStage = 0;
                [self toast:(gFBQPostSentPost ? @"Đã đăng bài ✓" : @"Màn soạn bài đã đóng nhưng chưa bấm Đăng")];
                return;
            }
            gFBQPostQuiet = 0;
            if (gFBQPostPresses < 10) {
                UIView *btn = nil;
                if (hasReview) btn = [self postFindLabelEqual:@[@"tiếp tục", @"continue"] in:all];
                if (!btn && hasWho) btn = [self postFindLabelEqual:@[@"xong", @"done"] in:all];
                if (!btn && !gFBQPostSentPost) {
                    btn = [self postFindLabelEqual:@[@"đăng", @"post"] in:all];
                    if (btn) gFBQPostSentPost = YES;
                    else if (composerOpen && !previewOpen) btn = [self postFindLabelEqual:@[@"tiếp", @"next"] in:all];
                }
                if (btn) {
                    FBQActivateView(btn);
                    gFBQPostPresses++;
                    gFBQPostTicks = 0;
                    [self postNext:5];
                    return;
                }
            }
            if (gFBQPostTicks > 16) {
                [self postFail:(gFBQPostSentPost ? @"đã bấm Đăng nhưng màn hình chưa đóng" : @"không thấy nút để đi tiếp (gửi dump màn hiện tại)")];
                return;
            }
            [self postNext:5];
            return;
        }
        default:
            gFBQPostBusy = NO;
            return;
    }
}

#pragma mark Vòng lặp hợp nhất (Like + Bình luận + Kết bạn gợi ý)

- (void)showCommentTexts {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nội dung bình luận"
                                                               message:@"Ngăn cách nhiều câu bằng dấu |, mỗi lần chọn ngẫu nhiên một câu."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [Defs() stringForKey:@"fbq.commentText"];
        tf.placeholder = @"Câu 1|Câu 2|Câu 3";
    }];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *s = wa; if (!s) return;
        [Defs() setObject:(s.textFields.firstObject.text ?: @"") forKey:@"fbq.commentText"];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

- (NSString *)pickCommentText {
    NSString *raw = [Defs() stringForKey:@"fbq.commentText"] ?: @"";
    NSMutableArray<NSString *> *pool = [NSMutableArray array];
    for (NSString *p in [raw componentsSeparatedByString:@"|"]) {
        NSString *t = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [pool addObject:t];
    }
    if (!pool.count) return nil;
    return pool[arc4random_uniform((uint32_t)pool.count)];
}

- (void)unifiedAbort:(UIWindow *)win {
    FBQExitCommentAndScroll(win);
    FBQResetCommentCounters();
    gSendTapIssued = NO;
    gUnifiedState = FBUnifiedStateCooldown;
}

- (void)pymkTap:(UIView *)v win:(UIWindow *)win before:(NSString *)before mutual:(NSInteger)mutual
       strategy:(int)st first:(int)first {
    if (st > 4) st = 0;                                   // quay vòng nếu bắt đầu từ cách giữa chừng
    FBQPymkFireStrategy(v, win, st);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (FBQPymkStateChanged(v, before)) {
            gFBQPymkTapPending = NO;
            gFBQPymkStartStrategy = st;
            gFBQPymkFails = 0;
            BumpFriends();
            gFBQHomeAddSessionCount++;
            [self toast:[NSString stringWithFormat:@"Đã gửi kết bạn (%ld bạn chung) • %ld/%ld • cách %d",
                         (long)mutual, (long)FriendsToday(), (long)CfgFriendLimit(), st]];
            return;
        }
        int next = (st + 1) % 5;
        if (next == first) {                              // đã thử đủ 5 cách
            gFBQPymkTapPending = NO;
            gFBQPymkFails++;
            if (gFBQPymkFails >= 3) {
                gFBQHomeAddSessionCount = kFBQMaxHomeAddsPerSession;
                [self toast:@"Dừng tự kết bạn: bấm nút không có tác dụng (gửi mình dump màn hình này)"];
            } else {
                [self toast:@"Bấm Kết bạn không có phản hồi, bỏ qua người này"];
            }
            return;
        }
        [self pymkTap:v win:win before:before mutual:mutual strategy:next first:first];
    });
}

- (BOOL)tryHomePYMK:(UIWindow *)win {
    if (gFBQPymkTapPending) return YES;     // đang chờ kết quả một lần bấm
    if (gFBQHomeAddSessionCount >= kFBQMaxHomeAddsPerSession) return NO;
    if (FriendsToday() >= CfgFriendLimit()) {
        static CFAbsoluteTime lastWarn = 0;
        if (CFAbsoluteTimeGetCurrent() - lastWarn > 60) {
            lastWarn = CFAbsoluteTimeGetCurrent();
            [self toast:[NSString stringWithFormat:@"Đã đủ giới hạn kết bạn hôm nay (%ld/%ld)",
                         (long)FriendsToday(), (long)CfgFriendLimit()]];
        }
        return NO;
    }

    // Quét theo nhãn nút như "Kết bạn hàng loạt" (không phụ thuộc ID của ô gợi ý)
    NSMutableArray<UIView *> *all = [NSMutableArray array];
    CollectViews(win, all);
    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(100, 0, 60, 0));
    NSMutableArray<NSDictionary *> *cands = [NSMutableArray array];

    for (UIView *v in all) {
        if (v == self.button || v == self.friendButton || v == self.groupButton) continue;
        if (!(v.isAccessibilityElement || [v isKindOfClass:UIControl.class])) continue;
        if (!IsAddFriendLabel(v.accessibilityLabel)) continue;
        // nhãn con "Thêm bạn bè" nằm trong nút chính friending-text-button-add: bỏ, dùng nút chính
        if (![v.accessibilityIdentifier isEqualToString:@"friending-text-button-add"] &&
            FBQAncestorWithID(v.superview, @"friending-text-button-add", 4)) continue;
        CGRect r = [v convertRect:v.bounds toView:win];
        CGPoint c = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
        if (!CGRectContainsPoint(zone, c)) continue;

        UIView *person = FBQAncestorWithIDPrefix(v, @"pymk-feed-unit-person-", 10);
        NSString *key = person.accessibilityIdentifier.length ? person.accessibilityIdentifier
                                                              : [self candidateKeyForButton:v win:win];
        if ([gFBQAddedHomeUIDs containsObject:key]) continue;
        NSInteger mutual = person ? FBQMutualInContainer(person) : MutualCountForAddButton(v, win);
        [cands addObject:@{ @"view": v, @"key": key, @"mutual": @(mutual), @"y": @(c.y) }];
    }
    if (!cands.count) {
        // Hết thẻ đang hiện: vuốt băng gợi ý sang ngang để lấy thêm
        UIScrollView *car = gFBQPymkCarousel;
        if (car && car.window && gFBQPymkSwipes < 8 && !car.isTracking && !car.isDragging && !car.isDecelerating) {
            CGFloat maxX = car.contentSize.width + car.adjustedContentInset.right - car.bounds.size.width;
            if (car.contentOffset.x < maxX - 2) {
                gFBQPymkSwipes++;
                CGFloat nx = MIN(maxX, car.contentOffset.x + car.bounds.size.width * 0.8);
                [UIView animateWithDuration:0.45 animations:^{
                    car.contentOffset = CGPointMake(nx, car.contentOffset.y);
                }];
                return YES;
            }
        }
        gFBQPymkCarousel = nil;
        gFBQPymkSwipes = 0;
        return NO;
    }

    [cands sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        NSInteger mx = [x[@"mutual"] integerValue], my = [y[@"mutual"] integerValue];
        if (mx != my) return (mx > my) ? NSOrderedAscending : NSOrderedDescending;
        return [x[@"y"] compare:y[@"y"]];
    }];

    NSDictionary *pick = cands.firstObject;
    UIView *v = pick[@"view"];
    NSInteger mutual = [pick[@"mutual"] integerValue];
    [gFBQAddedHomeUIDs addObject:pick[@"key"]];

    // nhớ băng gợi ý (UIScrollView ngang chứa nút) để vuốt tiếp
    UIView *carView = FBQAncestorWithID(v, @"pymk-feed-unit-people", 14);   // FBHScrollComponentCollectionView
    if ([carView isKindOfClass:UIScrollView.class]) {
        gFBQPymkCarousel = (UIScrollView *)carView;
        gFBQPymkSwipes = 0;
    } else {
        UIView *up = v.superview;
        for (int i = 0; up && up != win && i < 14; i++, up = up.superview) {
            if (![up isKindOfClass:UIScrollView.class]) continue;
            UIScrollView *sv = (UIScrollView *)up;
            if (sv.contentSize.width > sv.bounds.size.width * 1.2 && sv.bounds.size.height < win.bounds.size.height * 0.7) {
                gFBQPymkCarousel = sv;
                gFBQPymkSwipes = 0;
                break;
            }
        }
    }

    NSString *before = v.accessibilityLabel ?: @"";
    gFBQPymkTapPending = YES;
    [self pymkTap:v win:win before:before mutual:mutual strategy:gFBQPymkStartStrategy first:gFBQPymkStartStrategy];
    return YES;
}

- (BOOL)tryOpenCommentOnVisiblePost:(UIWindow *)win {
    if (gFBQCommentSessionCount >= kFBQMaxCommentsPerSession) return NO;
    NSMutableArray<UIView *> *headers = [NSMutableArray array];
    FBQCollectViewsWithIDPrefix(win, @"cell-header-title", headers);
    if (!headers.count) return NO;

    CGRect zone = UIEdgeInsetsInsetRect(win.bounds, UIEdgeInsetsMake(110, 0, 90, 0));
    for (UIView *h in headers) {
        CGRect hr = [h convertRect:h.bounds toView:win];
        if (!CGRectContainsPoint(zone, CGPointMake(CGRectGetMidX(hr), CGRectGetMidY(hr)))) continue;

        UIView *cell = FBQPostCellForHeader(h, win);
        NSString *key = FBQBuildPostKey(cell);
        if ([key isEqualToString:@"||"] || [gFBQCommentedKeys containsObject:key]) continue;

        NSInteger reacts = 0, cmts = 0;
        FBQPostCounts(cell, &reacts, &cmts);
        if (reacts < kFBQMinReactionsForComment || cmts < kFBQMinCommentsForComment) continue;

        UIView *btn = FBQFindCommentButton(cell);
        if (!btn) continue;

        [gFBQCommentedKeys addObject:key];      // đánh dấu đã thử ngay để không lặp vô hạn
        gFBQPendingKey = key;
        [self toast:[NSString stringWithFormat:@"Mở bình luận (👍%ld · 💬%ld)", (long)reacts, (long)cmts]];
        FBQActivateView(btn);
        return YES;
    }
    return NO;
}

- (void)unifiedTick:(BOOL)reels {
    if (!FBQLicenseGate()) { self.running = NO; return; }
    UIWindow *win = HostWindow(); if (!win) return;
    if (!gFBQLikedKeys) gFBQLikedKeys = [NSMutableSet set];
    if (!gFBQCommentedKeys) gFBQCommentedKeys = [NSMutableSet set];
    if (!gFBQAddedHomeUIDs) gFBQAddedHomeUIDs = [NSMutableSet set];

    switch (gUnifiedState) {
        case FBUnifiedStateCooldown:
            gUnifiedState = FBUnifiedStateIdle;
            return;

        case FBUnifiedStateWaitingComposer: {
            if (FBQFocusComposer()) {
                gComposerWaitTicks = 0;
                gUnifiedState = FBUnifiedStateTypingComment;
            } else if (++gComposerWaitTicks > kFBQMaxComposerWaitTicks) {
                [self toast:@"Không mở được ô bình luận"];
                [self unifiedAbort:win];
            }
            return;
        }

        case FBUnifiedStateTypingComment: {
            NSString *txt = [self pickCommentText];
            if (!txt.length) { [self toast:@"Chưa có nội dung bình luận"]; [self unifiedAbort:win]; return; }
            __block BOOL typed = NO;
            FBQTypeCommentText(txt, ^(BOOL ok) { typed = ok; });
            if (typed) {
                gSendTapIssued = NO;
                gSendRetryTicks = 0;
                gUnifiedState = FBUnifiedStateSendingComment;
            } else if (++gComposerWaitTicks > kFBQMaxComposerWaitTicks) {
                [self toast:[NSString stringWithFormat:@"Không gõ được bình luận (%@)", gFBQTypeInfo]];
                [self unifiedAbort:win];
            }
            return;
        }

        case FBUnifiedStateSendingComment: {
            UIView *btn = FBQFindSendButtonAnyWindow();
            if (!gSendTapIssued) {
                if (btn) {
                    FBQActivateView(btn);
                    gSendTapIssued = YES;
                } else if (++gSendRetryTicks > kFBQMaxSendRetryTicks) {
                    [self toast:@"Không thấy nút gửi"];
                    [self unifiedAbort:win];
                }
                return;
            }
            if (!btn) {      // nút gửi biến mất = đã đăng
                gFBQCommentSessionCount++;
                [self toast:[NSString stringWithFormat:@"Đã bình luận ✓ (%ld/%ld)",
                             (long)gFBQCommentSessionCount, (long)kFBQMaxCommentsPerSession]];
                [self unifiedAbort:win];
            } else if (++gSendRetryTicks > kFBQMaxSendRetryTicks) {
                [self toast:@"Chưa xác nhận được đã gửi"];
                [self unifiedAbort:win];
            }
            return;
        }

        case FBUnifiedStateIdle:
        case FBUnifiedStateScanning:
        default:
            break;
    }

    gUnifiedState = FBUnifiedStateScanning;

    if ([Defs() boolForKey:@"fbq.homePYMK"]) {
        if ([self tryHomePYMK:win]) { gFBQPymkBurst = YES; return; }
        gFBQPymkBurst = NO;
    }
    if ([Defs() boolForKey:@"fbq.autoComment"] && [self tryOpenCommentOnVisiblePost:win]) {
        FBQResetCommentCounters();
        gSendTapIssued = NO;
        gUnifiedState = FBUnifiedStateWaitingComposer;
        return;
    }
    [self tickReels:reels];     // cuộn feed + Like như cũ
}

@end

#pragma mark - Cầu nối URL cho bản clone: fb2 sang fb

// Bản clone chỉ đăng ký scheme "fb2" để link mở đúng clone, không tranh với Facebook gốc.
// App Facebook chỉ hiểu link dạng fb://..., nên khi nhận link của clone ta đổi lại trước khi đưa cho app:
//   fb2://uid/1993849903  ->  fb://profile/1993849903   (mở trang cá nhân theo UID)
//   fb2://<đường dẫn khác> ->  fb://<đường dẫn khác>
static BOOL FBQIsCloneScheme(NSString *sc) {
    NSString *l = sc.lowercaseString;
    return [l isEqualToString:@"fb2"] || [l isEqualToString:@"fbclone2"];
}

static NSURL *FBQCloneRewriteURL(NSURL *url) {
    if (![url isKindOfClass:NSURL.class] || !FBQIsCloneScheme(url.scheme)) return url;
    NSString *abs = url.absoluteString;
    NSRange r = [abs rangeOfString:@":"];
    if (r.location == NSNotFound) return url;
    NSString *rest = [abs substringFromIndex:r.location + 1];          // "//uid/123" hoặc "uid/123"
    while ([rest hasPrefix:@"/"]) rest = [rest substringFromIndex:1];

    if ([rest.lowercaseString hasPrefix:@"uid/"]) {
        NSString *uid = [rest substringFromIndex:4];
        NSRange q = [uid rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
        if (q.location != NSNotFound) uid = [uid substringToIndex:q.location];
        if (uid.length) {
            NSURL *pu = [NSURL URLWithString:[@"fb://profile/" stringByAppendingString:uid]];
            if (pu) return pu;
        }
    }
    NSURL *nu = [NSURL URLWithString:[@"fb://" stringByAppendingString:rest]];
    return nu ?: url;
}

static IMP gFBQOrigOpenURLOptions = NULL;
static IMP gFBQOrigOpenURLLegacy = NULL;
static IMP gFBQOrigHandleOpenURL = NULL;
static IMP gFBQOrigSetDelegate = NULL;
static BOOL gFBQBridgeInstalled = NO;

static BOOL FBQSwOpenURLOptions(id self, SEL _cmd, UIApplication *app, NSURL *url, NSDictionary *opts) {
    return ((BOOL (*)(id, SEL, UIApplication *, NSURL *, NSDictionary *))gFBQOrigOpenURLOptions)(self, _cmd, app, FBQCloneRewriteURL(url), opts);
}
static BOOL FBQSwOpenURLLegacy(id self, SEL _cmd, UIApplication *app, NSURL *url, NSString *src, id ann) {
    return ((BOOL (*)(id, SEL, UIApplication *, NSURL *, NSString *, id))gFBQOrigOpenURLLegacy)(self, _cmd, app, FBQCloneRewriteURL(url), src, ann);
}
static BOOL FBQSwHandleOpenURL(id self, SEL _cmd, UIApplication *app, NSURL *url) {
    return ((BOOL (*)(id, SEL, UIApplication *, NSURL *))gFBQOrigHandleOpenURL)(self, _cmd, app, FBQCloneRewriteURL(url));
}

static void FBQInstallCloneURLBridge(void) {
    if (gFBQBridgeInstalled) return;
    id del = UIApplication.sharedApplication.delegate;
    if (!del) return;
    gFBQBridgeInstalled = YES;
    Class c = [del class];
    Method m = class_getInstanceMethod(c, @selector(application:openURL:options:));
    if (m) gFBQOrigOpenURLOptions = method_setImplementation(m, (IMP)FBQSwOpenURLOptions);
    m = class_getInstanceMethod(c, @selector(application:openURL:sourceApplication:annotation:));
    if (m) gFBQOrigOpenURLLegacy = method_setImplementation(m, (IMP)FBQSwOpenURLLegacy);
    m = class_getInstanceMethod(c, @selector(application:handleOpenURL:));
    if (m) gFBQOrigHandleOpenURL = method_setImplementation(m, (IMP)FBQSwHandleOpenURL);
}

// Cài ngay khi app gán delegate (sớm hơn mọi lần mở link lúc khởi động nguội)
static void FBQSwSetDelegate(id self, SEL _cmd, id delegate) {
    ((void (*)(id, SEL, id))gFBQOrigSetDelegate)(self, _cmd, delegate);
    FBQInstallCloneURLBridge();
}

static void FBQHookCloneURLBridge(void) {
    Method m = class_getInstanceMethod(UIApplication.class, @selector(setDelegate:));
    if (m) gFBQOrigSetDelegate = method_setImplementation(m, (IMP)FBQSwSetDelegate);
    FBQInstallCloneURLBridge();     // phòng trường hợp delegate đã có sẵn
}

#pragma mark - Entry

__attribute__((constructor)) static void FBQInit(void) {
    FBQHookCloneURLBridge();
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { FBQInstallCloneURLBridge(); }];
    __block id obs = [NSNotificationCenter.defaultCenter
        addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            [NSNotificationCenter.defaultCenter removeObserver:obs];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [[FBQController shared] install];
            });
        }];
}
