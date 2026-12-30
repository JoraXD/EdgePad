#import "Hardware.h"
#import <CoreGraphics/CoreGraphics.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <stdatomic.h>

// MultitouchSupport, 64-bit contact-frame ABI. Copy the useful fields before returning.
typedef struct {
    int32_t frame;
    double time;
    int32_t identity, state, finger, hand;
    float x,y,vx,vy;
    float size;
    int32_t zero;
    float angle, major, minor, mmX, mmY, mmVX, mmVY;
    int32_t reserved[2];
    float density;
} Contact;
_Static_assert(sizeof(Contact)==96 && offsetof(Contact,x)==32, "Unexpected contact layout");
typedef int32_t (*Callback)(void *,const Contact *,int32_t,double,int32_t);
// Main-thread enumeration; callback state is protected independently of device lifecycle.
@interface EPInputDevice : NSObject
@property(nonatomic) void *device;
@property(nonatomic) uint64_t token;
@property(nonatomic) int kind;
@property(nonatomic) BOOL tracking;
@property(nonatomic) BOOL waitForLift;
@property(nonatomic) BOOL hasHoldOrigin;
@property(nonatomic) double holdX;
@property(nonatomic) double holdY;
@property(nonatomic) BOOL hasActiveIdent;
@property(nonatomic) int32_t activeIdent;
@end
@implementation EPInputDevice
- (void)dealloc { if (_device) CFRelease(_device); }
@end
static NSObject *deviceLock;
static NSMutableDictionary<NSValue *, EPInputDevice *> *callbackDevices;
static NSMutableDictionary<NSNumber *, EPInputDevice *> *devices;
static FrameSink receiver;
static bool (*running)(void *);
static int (*start)(void *,int);
static int (*stop)(void *);
static void (*reg)(void *,Callback);
static void (*unreg)(void *,Callback);
static CFArrayRef (*listDevices)(void);
static void *(*createDefault)(void);
static int (*getFamily)(void *,int *);
static int (*getID)(void *,uint64_t *);

static _Atomic uint64_t gestureHold = kCGEventFlagMaskCommand;

void setGestureHold(uint64_t flags) {
    const uint64_t mask = kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn;
    flags &= mask;
    atomic_store(&gestureHold, flags ? flags : kCGEventFlagMaskCommand);
}

bool gestureHoldActive(void) {
    CGEventFlags f = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    const CGEventFlags mask = kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn;
    return (f & mask) == atomic_load(&gestureHold) &&
      !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft) &&
      !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonRight);
}

static int32_t frame(void *device,const Contact *data,int32_t n,double t,int32_t num) {
    bool held = gestureHoldActive();
    @synchronized(deviceLock) {
        EPInputDevice *entry=callbackDevices[[NSValue valueWithPointer:device]];
        if (!entry) return 0;
        int count=0, ident=0;
        double x=0,y=0;
        BOOL sawActive=NO;
        int activeIdent=0;
        double activeX=0, activeY=0;
        if(data && n>0 && n<=16) {
            for(int i=0;i<n;++i) {
                if(data[i].state!=3 && data[i].state!=4) continue;
                // Trackpads often report a palm or a second faint contact. Keep the
                // finger that started the gesture instead of dropping to count>1.
                if(entry.kind==0 && data[i].major>9.f) continue;
                count++;
                ident=data[i].identity;
                x=data[i].x; y=data[i].y;
                if(entry.hasActiveIdent && data[i].identity==entry.activeIdent) {
                    sawActive=YES;
                    activeIdent=data[i].identity;
                    activeX=data[i].x; activeY=data[i].y;
                }
            }
        }
        if(sawActive) {
            ident=activeIdent; x=activeX; y=activeY;
            if(count>1) count=1;
        }
        // A resting finger is not a gesture when the hold modifiers are pressed for a shortcut.
        // Once that finger swipes, treat it as a hold gesture without requiring a lift.
        if (entry.kind == 1) {
            if (!count) {
                entry.waitForLift=NO;
                entry.hasHoldOrigin=NO;
            } else if (!held) {
                entry.waitForLift=YES;
                entry.hasHoldOrigin=NO;
            } else if (entry.waitForLift) {
                if (!entry.hasHoldOrigin) {
                    entry.holdX=x; entry.holdY=y; entry.hasHoldOrigin=YES;
                } else {
                    double dx=x-entry.holdX, dy=y-entry.holdY;
                    if (dx*dx+dy*dy >= 0.006*0.006) {
                        entry.waitForLift=NO;
                        entry.hasHoldOrigin=NO;
                    }
                }
            }
        }
        bool eligible=held && !entry.waitForLift;
        if (!entry.tracking && (!eligible || !count)) {
            entry.hasActiveIdent=NO;
            return 0;
        }
        entry.tracking=eligible && count>0;
        if(entry.tracking) {
            entry.hasActiveIdent=YES;
            entry.activeIdent=ident;
        } else {
            entry.hasActiveIdent=NO;
        }
        if(receiver) receiver(entry.token,entry.kind,eligible ? count : 0,ident,x,y,eligible);
    }
    return 0;
}

static void *framework(NSString *name) {
    NSString *path=[NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@",name,name];
    return dlopen(path.fileSystemRepresentation, RTLD_LOCAL|RTLD_LAZY);
}

static int kindForDevice(void *device) {
    int family=0;
    if (getFamily && getFamily(device,&family)==0 &&
        (family==112 || family==113 || family==218)) return 1;
    return 0;
}

static void forgetDevice(EPInputDevice *entry) {
    // Drop callbacks before stopping; never hold the callback lock across private API calls.
    @synchronized(deviceLock) {
        [callbackDevices removeObjectForKey:[NSValue valueWithPointer:entry.device]];
        if(receiver) receiver(entry.token,entry.kind,0,0,0,0,false);
    }
    unreg(entry.device,frame);
    stop(entry.device);
    [devices removeObjectForKey:@(entry.token)];
}

static void addDevice(void *device,uint64_t token) {
    EPInputDevice *entry=[EPInputDevice new];
    entry.device=(void *)CFRetain(device);
    entry.token=token;
    entry.kind=kindForDevice(device);
    devices[@(token)]=entry;
    @synchronized(deviceLock) { callbackDevices[[NSValue valueWithPointer:device]]=entry; }
    reg(device,frame);
    start(device,0);
}

uint32_t refreshTouchDevices(FrameSink sink) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        deviceLock=[NSObject new];
        callbackDevices=[NSMutableDictionary new];
        devices=[NSMutableDictionary new];
        void *lib=framework(@"MultitouchSupport");
        if (!lib) return;
        createDefault=dlsym(lib,"MTDeviceCreateDefault");
        listDevices=dlsym(lib,"MTDeviceCreateList");
        getFamily=dlsym(lib,"MTDeviceGetFamilyID");
        getID=dlsym(lib,"MTDeviceGetDeviceID");
        reg=dlsym(lib,"MTRegisterContactFrameCallback");
        unreg=dlsym(lib,"MTUnregisterContactFrameCallback");
        start=dlsym(lib,"MTDeviceStart");
        stop=dlsym(lib,"MTDeviceStop");
        running=dlsym(lib,"MTDeviceIsRunning");
    });
    if (!reg || !start) return 0;
    @synchronized(deviceLock) { if (sink) receiver=sink; }
    // Require stable IDs and safe teardown before polling a live device list.
    if (listDevices && getID && getFamily && unreg && stop) {
        CFArrayRef list=listDevices();
        if (list) {
            NSMutableSet<NSNumber *> *seen=[NSMutableSet new];
            for (CFIndex i=0;i<CFArrayGetCount(list);i++) {
                void *device=(void *)CFArrayGetValueAtIndex(list,i);
                uint64_t token=0;
                if (!device || getID(device,&token)!=0) continue;
                [seen addObject:@(token)];
                EPInputDevice *old=devices[@(token)];
                if (old && running && !running(old.device) && old.device!=device) {
                    forgetDevice(old); old=nil;
                }
                if (!old) addDevice(device,token);
                else if (running && !running(old.device)) start(old.device,0);
            }
            for (NSNumber *key in devices.allKeys) {
                if (![seen containsObject:key]) forgetDevice(devices[key]);
            }
            CFRelease(list);
        }
    } else if (devices.count==0 && createDefault) {
        // Preserve the original single-device behavior on systems missing private symbols.
        void *device=createDefault();
        if (device) {
            addDevice(device,1);
            CFRelease(device);
        }
    } else {
        for (EPInputDevice *entry in devices.allValues)
            if (running && !running(entry.device)) start(entry.device,0);
    }
    uint32_t mask=0;
    for (EPInputDevice *entry in devices.allValues)
        if (!running || running(entry.device)) mask |= 1u << entry.kind;
    return mask;
}

static AudioObjectID output;
static AudioObjectPropertyAddress levelProp;
static AudioObjectPropertyAddress muteProp={kAudioDevicePropertyMute,kAudioDevicePropertyScopeOutput,0};
static UInt32 readMute(void) {
    UInt32 mute=0, size=sizeof(mute);
    AudioObjectGetPropertyData(output,&muteProp,0,NULL,&size,&mute);
    return mute;
}
static AudioObjectID currentOutput(void) {
    AudioObjectPropertyAddress key={kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal,0};
    AudioObjectID id=0;
    UInt32 size=sizeof(id);
    return AudioObjectGetPropertyData(kAudioObjectSystemObject,&key,0,NULL,&size,&id)==noErr ? id : 0;
}

static int (*readDisplay)(CGDirectDisplayID,float *);
static int (*writeDisplay)(CGDirectDisplayID,float);
static CGDirectDisplayID display;
float getLevel(bool volume) {
    float v=-1;
    if(volume) {
        output=currentOutput();
        if(!output) return -1;
        AudioObjectPropertySelector candidates[]={kAudioHardwareServiceDeviceProperty_VirtualMainVolume,kAudioDevicePropertyVolumeScalar};
        for(int i=0;i<2;++i){
            levelProp=(AudioObjectPropertyAddress){candidates[i],kAudioDevicePropertyScopeOutput,0};
            UInt32 size=sizeof(v);
            Boolean writable=false;
            if(AudioObjectIsPropertySettable(output,&levelProp,&writable)==noErr && writable &&
               AudioObjectGetPropertyData(output,&levelProp,0,NULL,&size,&v)==noErr)
                return readMute()?0:v;
        }
        return -1;
    }
    if(!readDisplay || !writeDisplay) {
        void *lib=framework(@"DisplayServices");
        if(!lib) return -1;
        readDisplay=dlsym(lib,"DisplayServicesGetBrightness");
        writeDisplay=dlsym(lib,"DisplayServicesSetBrightness");
    }
    if(!readDisplay || !writeDisplay) return -1;
    CGDirectDisplayID ids[16]; uint32_t count=0;
    if(CGGetOnlineDisplayList(16,ids,&count)!=kCGErrorSuccess) return -1;
    for(uint32_t i=0;i<count;++i) {
        if(CGDisplayIsBuiltin(ids[i])==1 && CGDisplayIsActive(ids[i]) && readDisplay(ids[i],&v)==0){
            display=ids[i]; return v;
        }
    }
    return -1;
}

bool setLevel(bool volume,float value) {
    if(!isfinite(value) || value<0 || value>1) return false;
    if(!volume) return display && writeDisplay && writeDisplay(display,value)==0;
    if(!output || output!=currentOutput()) return false;
    if(AudioObjectSetPropertyData(output,&levelProp,0,NULL,sizeof(value),&value)!=noErr) return false;
    if(value>0 && readMute()){
        UInt32 off=0;
        return AudioObjectSetPropertyData(output,&muteProp,0,NULL,sizeof(off),&off)==noErr;
    }
    return true;
}

static Boolean (*sendMedia)(int,CFDictionaryRef);
static CFStringRef *interval;
bool hasMediaAPI(void) {
    if(sendMedia && interval) return true;
    void *lib=framework(@"MediaRemote");
    if(!lib) return false;
    sendMedia=dlsym(lib,"MRMediaRemoteSendCommand");
    interval=dlsym(lib,"kMRMediaRemoteOptionSkipInterval");
    return sendMedia && interval && *interval;
}
bool skipMedia(int seconds) {
    if(!hasMediaAPI() || !seconds) return false;
    NSDictionary *options=@{(__bridge NSString *)*interval:@(abs(seconds))};
    return sendMedia(seconds>0?17:18,(__bridge CFDictionaryRef)options);
}

// Request the traditional macOS bezel from the system helper. The manager
// entry point on recent macOS can return normally without showing a window.
@protocol EPIndicator
- (void)showImage:(NSInteger)symbol onDisplayID:(uint32_t)screen priority:(uint32_t)priority
    msecUntilFade:(uint32_t)delay filledChiclets:(uint32_t)filled
    totalChiclets:(uint32_t)total locked:(BOOL)locked;
@end

static NSXPCConnection *bezel;
static void forgetBezel(NSXPCConnection *connection) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!connection || bezel != connection) return;
        bezel = nil;
        connection.invalidationHandler = nil;
        connection.interruptionHandler = nil;
        [connection invalidate];
    });
}

bool systemIndicator(bool volume, double level) {
    if(!isfinite(level) || level<0 || level>1) return false;
    CGDirectDisplayID screen = !volume && display ? display : CGMainDisplayID();
    if (!screen) return false;
    @try {
        if (!bezel) {
            NSXPCConnection *client = [[NSXPCConnection alloc] initWithMachServiceName:@"com.apple.OSDUIHelper" options:0];
            if (!client) return false;
            client.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(EPIndicator)];
            __weak NSXPCConnection *weakClient = client;
            client.invalidationHandler = ^{ forgetBezel(weakClient); };
            client.interruptionHandler = ^{ forgetBezel(weakClient); };
            bezel = client;
            [client resume];
        }
        __weak NSXPCConnection *weakBezel = bezel;
        id<EPIndicator> remote = [bezel remoteObjectProxyWithErrorHandler:^(NSError *err){
            forgetBezel(weakBezel);
        }];
        if (!remote) return false;
        NSInteger icon = volume ? (level > 0 ? 3 : 4) : 1;
        [remote showImage:icon onDisplayID:screen priority:500 msecUntilFade:1000
            filledChiclets:(uint32_t)lround(level*100) totalChiclets:100 locked:NO];
        return true;
    } @catch (NSException *exception) {
        forgetBezel(bezel);
        return false;
    }
}

// Read only window ownership/geometry. No screen images or window titles.
bool systemIndicatorVisible(void) {
    if (!bezel) return false;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    for (NSDictionary *entry in windows) {
        if (![entry[(id)kCGWindowOwnerName] isEqualToString:@"OSDUIHelper"]) continue;
        if ([entry[(id)kCGWindowAlpha] doubleValue] <= 0) continue;
        NSDictionary *size = entry[(id)kCGWindowBounds];
        if ([size[@"Width"] doubleValue] > 16 && [size[@"Height"] doubleValue] > 16) return true;
    }
    return false;
}

// MenuBarClientCore controls only menu bar presentation. No changes to the
// user's per-app settings, no session in AutomaticAssessmentConfiguration.
@protocol EPMenuLayout
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)items
                  allowedBundleIdentifiers:(NSArray<NSString *> *)identifiers;
@end
@protocol EPMenuVisibility
- (void)activateWithConfiguration:(id)configuration completionHandler:(void (^)(NSError *))callback;
- (void)invalidate;
@end
static id<EPMenuVisibility> currentTray;
void trayStop(void) {
    id<EPMenuVisibility> old = currentTray;
    currentTray = nil;
    @try { [old invalidate]; } @catch (NSException *exception) {}
}

bool trayStart(NSArray<NSString *> *visible, void (^done)(bool)) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore",RTLD_LAZY|RTLD_LOCAL);
    });
    trayStop();
    @try {
        Class layout = NSClassFromString(@"MBAssessmentModeConfiguration");
        Class mode = NSClassFromString(@"MBAssessmentModeAssertion");
        NSString *own = NSBundle.mainBundle.bundleIdentifier;
        if (!own || ![visible containsObject:own] ||
            ![layout instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)] ||
            ![mode instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)] ||
            ![mode instancesRespondToSelector:@selector(invalidate)]) return false;
        NSMutableArray *system = [NSMutableArray array];
        for (NSInteger i=0;i<256;i++) [system addObject:@(i)];
        id config = [(id<EPMenuLayout>)[layout alloc] initWithAllowedSystemItems:system allowedBundleIdentifiers:visible];
        currentTray = [[mode alloc] init];
        if (!currentTray || !config) { trayStop(); return false; }
        __weak id weakMode = currentTray;
        [currentTray activateWithConfiguration:config completionHandler:^(NSError *error) {
            BOOL ok = !error;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (currentTray && currentTray == weakMode) done(ok);
            });
        }];
        return true;
    } @catch (NSException *exception) { trayStop(); return false; }
}
