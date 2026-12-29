#pragma once
#include <stdint.h>
#include <stdbool.h>
typedef void (*FrameSink)(int count, int id, double x, double y, bool held);
bool startTrackpad(FrameSink _Nonnull sink);
bool commandOnly(void);
bool trackpadRunning(void);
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
