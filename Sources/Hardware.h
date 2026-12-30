#pragma once
#include <stdint.h>
#include <stdbool.h>
// Device kind: 0 = trackpad, 1 = Magic Mouse. Token identifies the hardware stream.
typedef void (*FrameSink)(uint64_t token, int kind, int count, int id, double x, double y, bool held);
uint32_t refreshTouchDevices(FrameSink _Nullable sink);
void setGestureHold(uint64_t flags);
bool gestureHoldActive(void);
float getLevel(bool volume);
bool setLevel(bool volume, float value);
bool skipMedia(int seconds);
bool hasMediaAPI(void);
bool systemIndicator(bool volume, double level);
bool systemIndicatorVisible(void);

#ifdef __OBJC__
#import <Foundation/Foundation.h>
bool trayStart(NSArray<NSString *> * _Nonnull visible, void (^ _Nonnull done)(bool));
void trayStop(void);
#endif
