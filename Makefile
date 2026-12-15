TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

INSTALL_TARGET_PROCESSES := Telegram

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := TelegramNoForceUpdate
TelegramNoForceUpdate_FILES := Tweak.m UpdateUIHook.m
TelegramNoForceUpdate_CFLAGS := -fobjc-arc -Wall
TelegramNoForceUpdate_FRAMEWORKS := UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
