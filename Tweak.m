#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <stdint.h>
#import <string.h>

// 第一层（根源）：在 MtProtoKit 的 MTRequest 上拦截 help.getAppUpdate 的响应解析。
//
// Telegram 13.0.0（release-13.0.0）的强制升级链路：
//   submodules/TelegramCore/Sources/State/AppUpdate.swift
//       network.request(Api.functions.help.getAppUpdate(source: "")) -> help.appUpdate
//       blocking = (flags & 1) != 0
//   submodules/TelegramCore/Sources/SyncCore/SyncCore_NetworkEngineSettings.swift
//       iOS 默认网络引擎是 mtProtoKit（macOS 才是 rust）
//   submodules/TelegramCore/Sources/Network/MtProtoKitEngine.swift
//       每个 RPC 请求都会被包装成 ObjC 的 MTRequest：
//       -[MTRequest setPayload:metadata:shortMetadata:responseParser:]
//       payload 是序列化后的 TL 函数体，前 4 字节为 constructor id
//   submodules/MtProtoKit/Sources/MTRequestMessageService.m
//       rpcResult = request.responseParser(resultData);   // 原始 TL 响应体
//
// TL 常量（submodules/TelegramApi/swift_scheme.tl 及 13.0.0 生成代码）：
//   help.getAppUpdate#522d5a7d source:string = help.AppUpdate;   -> 1378703997
//   help.appUpdate#ccbbce30 ...              = help.AppUpdate;   -> -860107216
//   help.noAppUpdate#c45a6536                = help.AppUpdate;   -> -1000708810
//
// 做法：对 payload 以 0x522d5a7d 开头的 MTRequest，把 responseParser 包一层：
// 不管服务端实际返回什么，都让原 parser 去解析 4 字节的 help.noAppUpdate#c45a6536。
// 于是 Swift 侧拿到的永远是 Api.help.AppUpdate.noAppUpdate，
// AppUpdateInfo(apiAppUpdate:) 返回 nil，stateManager.appUpdateInfo 始终为 nil，
// 升级页根本不会被创建；请求正常成功，不会触发错误重试。

static const uint32_t TGHelpGetAppUpdateSignature = 0x522d5a7dU;
static const uint32_t TGHelpNoAppUpdateSignature = 0xc45a6536U;

typedef void (*TGSetPayloadIMP)(id, SEL, NSData *, id, id, id (^)(NSData *));
static TGSetPayloadIMP TGOriginalSetPayload = NULL;

static void TGSetPayload(id self, SEL _cmd, NSData *payload, id metadata, id shortMetadata, id (^responseParser)(NSData *)) {
    if (TGOriginalSetPayload == NULL) {
        return;
    }

    if (payload.length >= sizeof(uint32_t) && responseParser != nil) {
        uint32_t signature = 0;
        memcpy(&signature, payload.bytes, sizeof(signature));
        if (signature == TGHelpGetAppUpdateSignature) {
            uint32_t noAppUpdateSignature = TGHelpNoAppUpdateSignature;
            NSData *fakeResponse = [NSData dataWithBytes:&noAppUpdateSignature length:sizeof(noAppUpdateSignature)];
            id (^replacementParser)(NSData *) = ^id(NSData *response) {
                return responseParser(fakeResponse);
            };
            NSLog(@"[TelegramNoForceUpdate] help.getAppUpdate intercepted at MTRequest -> help.noAppUpdate");
            TGOriginalSetPayload(self, _cmd, payload, metadata, shortMetadata, [replacementParser copy]);
            return;
        }
    }

    TGOriginalSetPayload(self, _cmd, payload, metadata, shortMetadata, responseParser);
}

static void TGInstallRootHook(void) {
    Class requestClass = objc_getClass("MTRequest");
    if (requestClass == Nil) {
        NSLog(@"[TelegramNoForceUpdate] MTRequest class not found, root hook skipped");
        return;
    }

    SEL selector = NSSelectorFromString(@"setPayload:metadata:shortMetadata:responseParser:");
    Method method = class_getInstanceMethod(requestClass, selector);
    if (method == NULL) {
        NSLog(@"[TelegramNoForceUpdate] -[MTRequest setPayload:metadata:shortMetadata:responseParser:] not found, root hook skipped");
        return;
    }

    TGOriginalSetPayload = (TGSetPayloadIMP)method_getImplementation(method);
    method_setImplementation(method, (IMP)TGSetPayload);
}

@interface TelegramNoForceUpdateRootHook : NSObject
@end

@implementation TelegramNoForceUpdateRootHook

+ (void)load {
    TGInstallRootHook();
}

@end
