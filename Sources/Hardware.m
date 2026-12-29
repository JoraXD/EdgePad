#import "Hardware.h"
#import <CoreGraphics/CoreGraphics.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>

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
static void *pad;
static FrameSink receiver;
static bool (*running)(void *);
static void (*start)(void *,int);

bool commandOnly(void) {
    CGEventFlags f = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    const CGEventFlags mask = kCGEventFlagMaskCommand|kCGEventFlagMaskControl|kCGEventFlagMaskAlternate|kCGEventFlagMaskShift|kCGEventFlagMaskSecondaryFn;
    return (f & mask) == kCGEventFlagMaskCommand &&
      !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft) &&
      !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonRight);
}

static int32_t frame(void *device,const Contact *data,int32_t n,double t,int32_t num) {
    static bool tracking = false;
    bool held = commandOnly();
    if (!held && !tracking) return 0;
    int count=0, ident=0;
    double x=0,y=0;
    if(data && n>0 && n<=16) {
        for(int i=0;i<n;++i) {
            if(data[i].state!=3 && data[i].state!=4) continue;
            count++;
            ident=data[i].identity;
            x=data[i].x; y=data[i].y;
        }
    }
    if(!tracking && !count) return 0;
    tracking = count>0;
    if(receiver) receiver(count,ident,x,y,held);
    return 0;
}

static void *framework(NSString *name) {
    NSString *path=[NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@",name,name];
    return dlopen(path.fileSystemRepresentation, RTLD_LOCAL|RTLD_LAZY);
}

bool trackpadRunning(void) { return pad && (!running || running(pad)); }
bool startTrackpad(FrameSink sink) {
    if(pad) { if(!trackpadRunning()) start(pad,0); return trackpadRunning(); }
    void *lib=framework(@"MultitouchSupport");
    if(!lib) return false;
    void *(*create)(void)=dlsym(lib,"MTDeviceCreateDefault");
    void (*reg)(void *,Callback)=dlsym(lib,"MTRegisterContactFrameCallback");
    start=dlsym(lib,"MTDeviceStart");
    running=dlsym(lib,"MTDeviceIsRunning");
    if(!create || !reg || !start) return false;
    pad=create();
    if(!pad) return false;
    receiver=sink;
    reg(pad,frame);
    start(pad,0);
    return trackpadRunning();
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
