#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <string.h>

// 第二层（兜底）：万一升级页还是被创建/呈现了（例如切到 Rust 网络引擎、或以后版本不再走
// MtProtoKit 的 MTRequest），在它 viewWillAppear: 时立刻从呈现层移除。
//
//   submodules/TelegramUI/Sources/ApplicationContext.swift
//       appUpdateInfo != nil -> updateInfoController(...) -> mainWindow.present(controller, on: .update)
//   submodules/TelegramUpdateUI/Sources/UpdateInfoController.swift
//       private class UpdateInfoController: ItemListController（运行时类名含 UpdateInfoController）
//   submodules/Display/Source/PresentationContext.swift
//       navigation_setDismiss(...) 之后 addSubview，再同步调用 controller.viewWillAppear(false)
//
// UIViewController+Navigation.m 把 presentingViewController 换成了
// UIViewControllerPresentingProxy，向它 dismiss 会同步回调 PresentationContext.dismiss(controller)，
// 把控制器从 controllers 数组和视图树里移除。

static BOOL TGIsForcedUpdateController(Class cls) {
    Class uiViewControllerClass = [UIViewController class];
    for (Class current = cls; current != Nil; current = class_getSuperclass(current)) {
        const char *name = class_getName(current);
        if (name != NULL) {
            // 12.0+：_TtC16TelegramUpdateUIP33_xxx20UpdateInfoController
            if (strstr(name, "UpdateInfoController") != NULL) {
                return YES;
            }
            // 兜底：TelegramUpdateUI 模块里类名带 Update 的 Controller 子类
            // （只看模块名之后的部分，避免误伤 "TelegramUpdateUI.ViewController" 这类普通控制器）
            const char *module = strstr(name, "TelegramUpdateUI");
            if (module != NULL) {
                const char *rest = module + strlen("TelegramUpdateUI");
                if (strstr(rest, "Update") != NULL && strstr(rest, "Controller") != NULL) {
                    return YES;
                }
            }
        }
        if (current == uiViewControllerClass) {
            break;
        }
    }
    return NO;
}

static IMP TGOriginalViewWillAppear = NULL;

static void TGViewWillAppear(id self, SEL _cmd, BOOL animated) {
    if (TGIsForcedUpdateController(object_getClass(self))) {
        UIViewController *controller = (UIViewController *)self;
        UIViewController *presenter = controller.presentingViewController;
        NSLog(@"[TelegramNoForceUpdate] dismissed forced update screen %s", class_getName(object_getClass(self)));
        if (presenter != nil) {
            [presenter dismissViewControllerAnimated:NO completion:nil];
        } else {
            [controller dismissViewControllerAnimated:NO completion:nil];
        }
        return;
    }

    if (TGOriginalViewWillAppear != NULL) {
        ((void (*)(id, SEL, BOOL))TGOriginalViewWillAppear)(self, _cmd, animated);
    }
}

static void TGInstallUIHook(void) {
    Method method = class_getInstanceMethod([UIViewController class], @selector(viewWillAppear:));
    if (method == NULL) {
        return;
    }
    TGOriginalViewWillAppear = method_getImplementation(method);
    method_setImplementation(method, (IMP)TGViewWillAppear);
}

@interface TelegramNoForceUpdateUIHook : NSObject
@end

@implementation TelegramNoForceUpdateUIHook

+ (void)load {
    TGInstallUIHook();
}

@end
