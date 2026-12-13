#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

#define fmt(...) [NSString stringWithFormat:__VA_ARGS__]
#define prefs NSUserDefaults.standardUserDefaults
static int (*readLight)(uint32_t,float*);
static int (*writeLight)(uint32_t,float);
static dispatch_queue_t bus;
static NSColor *blue(void){return NSColor.systemBlueColor;}
static NSString *ddc(NSString *uid, NSString *op, NSString *key, NSNumber *value) {
#ifdef MOCK_DEVICE
    if(value){NSLog(@"mock %@ %@",key,value);return @"Writing";}
    if([op isEqual:@"max"])return @"100";
    return @"50";
#endif
    NSTask *job=[NSTask new];
    job.executableURL=[NSBundle.mainBundle URLForAuxiliaryExecutable:@"m1ddc"];
    if(!job.executableURL)return nil;
    NSMutableArray *args=[@[@"display",uid,op,key] mutableCopy];
    if(value)[args addObject:value.stringValue];
    job.arguments=args;
    NSPipe *pipe=NSPipe.pipe;
    job.standardOutput=pipe;
    job.standardError=NSFileHandle.fileHandleWithNullDevice;
    if(![job launchAndReturnError:nil])return nil;
    [job waitUntilExit];
    if(job.terminationStatus)return nil;
    NSString *s=[[NSString alloc] initWithData:pipe.fileHandleForReading.readDataToEndOfFile encoding:NSUTF8StringEncoding];
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static int number(NSString *s){
    if(!s.length || [s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location!=NSNotFound)return -1;
    return s.intValue;
}
@interface Board:NSView @end
@implementation Board
-(BOOL)isFlipped{return YES;}
@end
@interface Screen:NSObject
@property NSScreen *screen;
@property NSString *uid,*name,*method;
@property uint32_t did;
@property int light,contrast,volume,warm,shade,revision;
@property NSMutableDictionary *limits,*tickets;
@property NSWindow *filter;
@property NSArray *modes;
@end
@implementation Screen
-(instancetype)init {
    if((self=[super init])){
        _light=_contrast=_volume=-1;
        _limits=[NSMutableDictionary new]; _tickets=[NSMutableDictionary new];
        _method=@"读取中";
    }return self;
}
-(void)tint {
    if(!self.warm&&!self.shade){[self.filter orderOut:nil];return;}
    if(!self.filter){
        NSWindow *w=[[NSWindow alloc]initWithContentRect:self.screen.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        w.opaque=NO;w.hasShadow=NO;w.ignoresMouseEvents=YES;w.level=NSStatusWindowLevel-1;
        w.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorStationary|NSWindowCollectionBehaviorIgnoresCycle;
        self.filter=w;
    }
    CGFloat a=self.shade/100., b=self.warm*.0024*(1-a);
    self.filter.backgroundColor=[NSColor colorWithSRGBRed:b/(a+b) green:.48*b/(a+b) blue:.08*b/(a+b) alpha:a+b];
    [self.filter setFrame:self.screen.frame display:YES];[self.filter orderFrontRegardless];
}
@end
static NSString *modeName(CGDisplayModeRef m){
    if(!m)return @"未知模式";
    double hz=CGDisplayModeGetRefreshRate(m);
    return fmt(@"%zu × %zu%@   ·   %@",CGDisplayModeGetWidth(m),CGDisplayModeGetHeight(m),CGDisplayModeGetPixelWidth(m)>CGDisplayModeGetWidth(m)?@"  HiDPI":@"",hz?fmt(@"%.4g Hz",hz):@"自动");
}
@interface Controller:NSObject<NSApplicationDelegate,NSPopoverDelegate>
@property NSStatusItem *item;
@property NSPopover *pop;
@property Board *board;
@property NSArray<Screen*> *screens;
@property NSInteger selected;
@property BOOL linked;
@property NSString *note;
@property NSAlert *alert;
@property uint32_t reverting;
@property id previous;
@property NSInteger seconds;
@property NSTimer *timer;
@property NSMutableArray *hotkeys;
-(void)adjust:(int)delta;
@end
static OSStatus keyAction(EventHandlerCallRef next,EventRef event,void *context){
    EventHotKeyID key={0};
    GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof(key),NULL,&key);
    if(key.signature!='Luma')return eventNotHandledErr;
    [(__bridge Controller*)context adjust:key.id==1?5:-5];return noErr;
}
@implementation Controller
-(void)applicationDidFinishLaunching:(NSNotification*)notification {
    bus=dispatch_queue_create("local.luma.ddc",DISPATCH_QUEUE_SERIAL);
    void *h=dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY);
#ifdef MOCK_DEVICE
    h=NULL;
#endif
    if(h){readLight=dlsym(h,"DisplayServicesGetBrightness");writeLight=dlsym(h,"DisplayServicesSetBrightness");}
    self.pop=[NSPopover new];self.pop.behavior=NSPopoverBehaviorTransient;self.pop.delegate=self;
    self.board=[[Board alloc]initWithFrame:NSMakeRect(0,0,394,560)];
    self.pop.contentViewController=[NSViewController new];self.pop.contentViewController.view=self.board;
    if([NSProcessInfo.processInfo.arguments containsObject:@"--check"]){
        [self scan];
        dispatch_async(bus,^{dispatch_async(dispatch_get_main_queue(),^{
            for(Screen *d in self.screens){
                self.selected=[self.screens indexOfObject:d];[self render];
                if(getenv("LUMA_PREVIEW")&&self.selected==0){
                    NSWindow *win=[[NSWindow alloc]initWithContentRect:self.board.bounds styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
                    self.board.wantsLayer=YES;self.board.layer.backgroundColor=NSColor.windowBackgroundColor.CGColor;win.contentView=self.board;[win display];
                    NSBitmapImageRep *rep=[self.board bitmapImageRepForCachingDisplayInRect:self.board.bounds];
                    [self.board cacheDisplayInRect:self.board.bounds toBitmapImageRep:rep];
                    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:@(getenv("LUMA_PREVIEW")) atomically:YES];
                }
                NSLog(@"%@ %@ %d%% contrast=%d volume=%d modes=%lu",d.name,d.method,d.light,d.contrast,d.volume,(unsigned long)d.modes.count);
                NSCAssert(d.light>=0&&d.modes.count,@"Missing data");
                for(NSView *view in self.board.subviews)NSCAssert(NSContainsRect(self.board.bounds,view.frame),@"Outside panel %@",view);
            }
            #ifdef MOCK_DEVICE
            NSCAssert(self.screens.count==3,@"test expects 3 screens");
            self.linked=YES;
            for(NSView *v in self.board.subviews){
                if([v isKindOfClass:NSSlider.class]&&[v.identifier isEqual:@"luminance"]&&v.tag==0){
                    [(NSSlider*)v setIntValue:42];[self slide:(NSSlider*)v];break;
                }
            }
            for(Screen *d in self.screens)NSCAssert(d.light==42,@"link sync failed");
            [self write:self.screens[0] key:@"contrast" value:61];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,300000000),dispatch_get_main_queue(),^{
                dispatch_async(bus,^{exit(0);});
            });
#else
            exit(self.screens.count?0:1);
#endif
        });});return;
    }
    self.item=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.image=[NSImage imageWithSystemSymbolName:@"sun.max.square" accessibilityDescription:@"Luma"];
    if(!self.item.button.image)self.item.button.title=@"Luma";
    self.item.button.toolTip=@"Luma · 显示器控制";
    self.item.button.target=self; self.item.button.action=@selector(toggle:);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(changed:) name:NSWorkspaceScreensDidWakeNotification object:nil];
    EventTypeSpec spec={kEventClassKeyboard,kEventHotKeyPressed};
    InstallApplicationEventHandler(keyAction,1,&spec,(__bridge void*)self,NULL);
    self.hotkeys=[NSMutableArray new];
    [self registerKeys];[self scan];
    if(![prefs boolForKey:@"shown"]){[prefs setBool:YES forKey:@"shown"];[self toggle:nil];}
}
-(void)registerKeys {
    for(NSValue *v in self.hotkeys)UnregisterEventHotKey(v.pointerValue);
    [self.hotkeys removeAllObjects];
    if(![prefs boolForKey:@"keys"])return;
    for(int i=1;i<=2;i++){
        EventHotKeyRef ref=NULL;
        if(RegisterEventHotKey(i==1?kVK_UpArrow:kVK_DownArrow,controlKey|optionKey,(EventHotKeyID){'Luma',i},GetApplicationEventTarget(),0,&ref)){
            [prefs setBool:NO forKey:@"keys"];[self registerKeys];self.note=@"快捷键已被占用";return;
        }
        [self.hotkeys addObject:[NSValue valueWithPointer:ref]];
    }
}
-(void)keys:(id)sender{[prefs setBool:![prefs boolForKey:@"keys"] forKey:@"keys"];[self registerKeys];[self render];}
-(void)toggle:(id)sender {
    if(self.pop.shown){[self.pop performClose:nil];return;}
    if(sender)[self scan];
    [self.pop showRelativeToRect:self.item.button.bounds ofView:self.item.button preferredEdge:NSRectEdgeMinY];
}
-(void)changed:(id)n {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scan) object:nil];
    [self performSelector:@selector(scan) withObject:nil afterDelay:.65];
}
-(void)scan {
    NSString *selected=self.screens.count?self.screens[self.selected].uid:nil;
    NSMutableArray *arr=[NSMutableArray new];
    NSArray *ordered=[NSScreen.screens sortedArrayUsingComparator:^NSComparisonResult(NSScreen *a,NSScreen *b){
        return [@(NSMidX(a.frame)) compare:@(NSMidX(b.frame))];
    }];
    self.selected=0;
    for(NSScreen *s in ordered){
        uint32_t did=[s.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        CFUUIDRef uuid=CGDisplayCreateUUIDFromDisplayID(did);
        if(!uuid)continue;
        NSString *uid=CFBridgingRelease(CFUUIDCreateString(NULL,uuid));CFRelease(uuid);
        Screen *d=nil;
        for(Screen *old in self.screens)if([old.uid isEqual:uid])d=old;
        if(!d)d=[Screen new];
        d.did=did;d.uid=uid;d.screen=s;[d tint];
        d.name=CGDisplayIsBuiltin(did)?@"内建显示屏":s.localizedName;
        if([uid isEqual:selected]||(!selected&&CGDisplayIsMain(did)))self.selected=arr.count;
        [arr addObject:d];
        float val=0;
        if(readLight&&writeLight&&readLight(did,&val)==0&&val>=0&&val<=1){
            d.light=round(val*100);d.method=@"系统";
        }else if(CGDisplayIsBuiltin(did)){
            d.light=100-d.shade;d.method=@"软件";
        }else [self probe:d];
    }
    for(Screen *old in self.screens)if(![arr containsObject:old])[old.filter orderOut:nil];
    self.screens=arr;[self render];
}
-(void)probe:(Screen*)d {
    int generation=++d.revision;
    dispatch_async(bus,^{
        NSMutableDictionary *values=[NSMutableDictionary new], *limits=[NSMutableDictionary new];
        for(NSString *k in @[@"luminance",@"contrast",@"volume"]){
            int n=number(ddc(d.uid,@"get",k,nil));
            if(n<0)continue;
            int max=number(ddc(d.uid,@"max",k,nil));
            if(max>0&&n<=max){values[k]=@(round(100.*n/max));limits[k]=@(max);}
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(generation!=d.revision||![self.screens containsObject:d])return;
            d.limits=limits;
            d.method=values[@"luminance"]?@"DDC":@"软件";
            d.light=values[@"luminance"]?[values[@"luminance"] intValue]:100-d.shade;
            d.contrast=values[@"contrast"]?[values[@"contrast"] intValue]:-1;
            d.volume=values[@"volume"]?[values[@"volume"] intValue]:-1;
            [self render];
        });
    });
}
-(void)write:(Screen*)d key:(NSString*)key value:(int)v {
    if(d.light<0&&[key isEqual:@"luminance"])return;
    if(![key isEqual:@"warm"]&&![key isEqual:@"shade"])d.revision++;
    v=MIN(100,MAX(0,v));
    if([key isEqual:@"warm"]){d.warm=v;[d tint];return;}
    if([key isEqual:@"shade"]){d.shade=MIN(85,v);[d tint];return;}
    if([key isEqual:@"luminance"]){
        if(d.light<0)return;
        if([d.method isEqual:@"系统"]){
            if(writeLight(d.did,v/100.f)){self.note=@"系统拒绝了亮度调整";return;}
            d.light=v;return;
        }
        if([d.method isEqual:@"软件"]){d.light=MAX(15,v);d.shade=100-d.light;[d tint];return;}
        d.light=v;
    }else [d setValue:@(v) forKey:key];
    int limit=[d.limits[key] intValue];if(!limit)return;
    NSNumber *raw=@(lround(v*limit/100.));
    NSNumber *ticket=@(d.revision);d.tickets[key]=ticket;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,70000000),dispatch_get_main_queue(),^{
        if(![d.tickets[key] isEqual:ticket]||![self.screens containsObject:d])return;
        dispatch_async(bus,^{
            NSString *r=ddc(d.uid,@"set",key,raw);
            if(![r hasPrefix:@"Writing"])dispatch_async(dispatch_get_main_queue(),^{
                self.note=fmt(@"%@ 写入失败，请检查 DDC/CI",d.name);[self probe:d];[self render];
            });
        });
    });
}
-(void)adjust:(int)delta {
    for(Screen *d in self.screens)if(d.light>=0){
        float value;
        if([d.method isEqual:@"系统"]&&readLight(d.did,&value)==0)d.light=round(value*100);
        [self write:d key:@"luminance" value:d.light+delta];
    }
    [self render];
}
-(void)slide:(NSSlider*)s {
    Screen *d=self.screens[s.tag];
    NSString *key=s.identifier;
    int v=s.intValue;
    if(self.linked&&[key isEqual:@"luminance"]){
        for(Screen *other in self.screens)if(other.light>=0)[self write:other key:key value:v];
    }else [self write:d key:key value:v];
    for(NSView *view in self.board.subviews){
        if(![view.identifier isEqual:key])continue;
        Screen *item=self.screens[view.tag];
        int current=[key isEqual:@"luminance"]?item.light:[[item valueForKey:key] intValue];
        if([view isKindOfClass:NSTextField.class])[(NSTextField*)view setStringValue:current<0?@"…":fmt(@"%d%%",current)];
        if([view isKindOfClass:NSSlider.class]&&view!=s)[(NSSlider*)view setIntValue:current];
    }
}
-(void)pick:(NSButton*)b {self.selected=b.tag;self.note=nil;[self render];}
-(void)link:(id)b {self.linked=!self.linked;[self render];}
-(void)identify:(id)sender {
    int i=0;
    for(Screen *d in self.screens){
        NSRect f=d.screen.frame;
        NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(NSMidX(f)-115,NSMidY(f)-49,230,98) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        w.opaque=NO;w.backgroundColor=NSColor.clearColor;w.level=NSPopUpMenuWindowLevel;w.ignoresMouseEvents=YES;
        w.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
        w.contentView.wantsLayer=YES;w.contentView.layer.cornerRadius=24;w.contentView.layer.backgroundColor=[NSColor.blackColor colorWithAlphaComponent:.82].CGColor;
        NSTextField *label=[NSTextField labelWithString:fmt(@"%d   %@",++i,d.name)];
        label.font=[NSFont boldSystemFontOfSize:21];label.textColor=NSColor.whiteColor;label.alignment=NSTextAlignmentCenter;
        label.frame=NSMakeRect(6,34,218,30);[w.contentView addSubview:label];[w orderFrontRegardless];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2200000000),dispatch_get_main_queue(),^{[w orderOut:nil];});
    }
}
-(void)save:(NSButton*)b {
    NSMutableDictionary *data=[NSMutableDictionary new];
    for(Screen *d in self.screens){
        if(d.light<0){self.note=@"请等待读取完成";[self render];return;}
        data[d.uid]=@[@(d.light),@(d.warm),@(d.shade),@(d.contrast),d.method];
    }
    [prefs setObject:data forKey:fmt(@"slot%ld",b.tag)];
    self.note=@"已保存当前各屏的亮度、对比度与滤镜";[self render];
}
-(void)load:(NSButton*)b {
    NSDictionary *data=[prefs dictionaryForKey:fmt(@"slot%ld",b.tag)];
    int count=0;
    for(Screen *d in self.screens){
        NSArray *v=data[d.uid];if(v.count!=5||![v[4] isEqual:d.method])continue;
        [self write:d key:@"luminance" value:[v[0] intValue]];
        [self write:d key:@"warm" value:[v[1] intValue]];
        [self write:d key:@"shade" value:[v[2] intValue]];
        if(d.contrast>=0&&[v[3] intValue]>=0)[self write:d key:@"contrast" value:[v[3] intValue]];
        count++;
    }
    self.note=fmt(@"已匹配 %d 块屏幕",count);[self render];
}
-(void)reset:(id)sender {
    for(Screen *d in self.screens){d.shade=d.warm=0;if([d.method isEqual:@"软件"])d.light=100;[d tint];}
    self.note=@"所有屏幕的滤镜已清除";[self render];
}
-(void)system:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Displays-Settings.extension"]];
}
-(void)refresh:(id)sender{self.note=nil;[self scan];}
-(void)quit:(id)sender{[NSApp terminate:nil];}
-(void)rollback {
    if(self.previous&&CGDisplayIsOnline(self.reverting)){
        if(CGDisplaySetDisplayMode(self.reverting,(__bridge CGDisplayModeRef)self.previous,NULL)!=kCGErrorSuccess){
            self.note=@"恢复失败，请打开系统显示设置";[self system:nil];
        }
    }
    self.previous=nil;
}
-(void)applicationWillTerminate:(NSNotification*)n{[self rollback];}
-(void)tick:(NSTimer*)timer {
    self.alert.informativeText=fmt(@"%ld 秒后自动恢复此前的显示模式。",--self.seconds);
    if(self.seconds<=0){[timer invalidate];[NSApp abortModal];}
}
-(void)mode:(NSMenuItem*)menu {
    Screen *d=self.screens[self.selected];
    id target=menu.representedObject;
    if(!target||self.previous)return;
    self.previous=CFBridgingRelease(CGDisplayCopyDisplayMode(d.did));self.reverting=d.did;
    if(!self.previous||CGDisplaySetDisplayMode(d.did,(__bridge CGDisplayModeRef)target,NULL)!=kCGErrorSuccess){
        self.previous=nil;self.note=@"系统无法切换到该模式";[self render];return;
    }
    [self.pop close];[NSApp activate];
    self.alert=[NSAlert new];self.alert.messageText=@"保留新的显示模式？";
    [self.alert addButtonWithTitle:@"保留"];[self.alert addButtonWithTitle:@"恢复"];
    self.seconds=16;[self tick:nil];
    self.timer=[NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSModalPanelRunLoopMode];
    NSModalResponse r=[self.alert runModal];[self.timer invalidate];self.alert=nil;
    if(r!=NSAlertFirstButtonReturn)[self rollback];else self.previous=nil;
    [self scan];
}
-(void)modes:(Screen*)d at:(int)y {
    NSPopUpButton *menu=[[NSPopUpButton alloc]initWithFrame:NSMakeRect(103,y,273,28) pullsDown:YES];
    id current=CFBridgingRelease(CGDisplayCopyDisplayMode(d.did));
    NSArray *all=CFBridgingRelease(CGDisplayCopyAllDisplayModes(d.did,(__bridge CFDictionaryRef)@{(__bridge NSString*)kCGDisplayShowDuplicateLowResolutionModes:@YES}));
    NSMutableDictionary *unique=[NSMutableDictionary new];
    for(id obj in all){
        CGDisplayModeRef m=(__bridge CGDisplayModeRef)obj;
        if(CGDisplayModeIsUsableForDesktopGUI(m))unique[modeName(m)]=obj;
    }
    NSString *title=modeName((__bridge CGDisplayModeRef)current);
    if(current)unique[title]=current;
    d.modes=[unique.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    [menu addItemWithTitle:title];
    for(NSString *group in @[@"HiDPI",@"标准分辨率"]){
        NSMenu *sub=[[NSMenu alloc]initWithTitle:group];
        NSMutableDictionary *resolutions=[NSMutableDictionary new];
        for(NSString *name in d.modes){
            if([name containsString:@"HiDPI"]!=[group isEqual:@"HiDPI"])continue;
            NSArray *parts=[name componentsSeparatedByString:@"   ·   "];
            NSString *res=parts.firstObject;
            NSMenuItem *row=resolutions[res];
            if(!row){
                row=[sub addItemWithTitle:res action:nil keyEquivalent:@""];
                row.submenu=[[NSMenu alloc]initWithTitle:res];
                resolutions[res]=row;
            }
            NSMenuItem *rate=[row.submenu addItemWithTitle:parts.lastObject action:@selector(mode:) keyEquivalent:@""];
            rate.target=self;rate.representedObject=unique[name];
            if([name isEqual:title]){rate.state=NSControlStateValueOn;row.state=NSControlStateValueOn;}
        }
        if(sub.numberOfItems){
            [menu addItemWithTitle:group];menu.lastItem.submenu=sub;
            if([title containsString:@"HiDPI"]==[group isEqual:@"HiDPI"])menu.lastItem.state=NSControlStateValueOn;
        }
    }
    menu.font=[NSFont systemFontOfSize:12];
    [self.board addSubview:menu];
}
-(NSTextField*)text:(NSString*)s x:(int)x y:(int)y w:(int)w size:(int)size bold:(BOOL)bold {
    NSTextField *t=[NSTextField labelWithString:s];t.frame=NSMakeRect(x,y,w,size+6);
    t.font=[NSFont systemFontOfSize:size weight:bold?NSFontWeightSemibold:NSFontWeightRegular];
    t.lineBreakMode=NSLineBreakByTruncatingTail;
    if(!bold)t.textColor=NSColor.secondaryLabelColor;
    [self.board addSubview:t];return t;
}
-(NSButton*)button:(NSString*)s action:(SEL)action x:(int)x y:(int)y w:(int)width {
    NSButton *b=[NSButton buttonWithTitle:s target:self action:action];
    b.bezelStyle=NSBezelStyleAccessoryBarAction;b.bordered=NO;b.frame=NSMakeRect(x,y,width,26);
    b.font=[NSFont systemFontOfSize:12 weight:NSFontWeightMedium];b.contentTintColor=blue();
    [self.board addSubview:b];return b;
}
-(void)box:(NSRect)r color:(NSColor*)color {
    NSView *v=[[NSView alloc]initWithFrame:r];v.wantsLayer=YES;
    v.layer.backgroundColor=color.CGColor;v.layer.cornerRadius=MIN(13,r.size.height/2);[self.board addSubview:v];
}
-(void)slider:(NSString*)key title:(NSString*)title val:(int)v index:(NSInteger)i y:(int)y {
    [self text:title x:27 y:y+3 w:78 size:12 bold:NO];
    NSSlider *s=[NSSlider sliderWithValue:MAX(0,v) minValue:[key isEqual:@"luminance"]&&[self.screens[i].method isEqual:@"软件"]?15:0 maxValue:[key isEqual:@"shade"]?85:100 target:self action:@selector(slide:)];
    s.frame=NSMakeRect(104,y,214,22);s.continuous=YES;s.tag=i;s.identifier=key;s.enabled=v>=0;
    if([key isEqual:@"warm"])s.trackFillColor=NSColor.systemOrangeColor;
    [self.board addSubview:s];
    NSTextField *t=[self text:v<0?@"…":fmt(@"%d%%",v) x:320 y:y+3 w:46 size:12 bold:YES];
    t.identifier=key;t.tag=i;t.alignment=NSTextAlignmentRight;t.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
}
-(void)render {
    if(!self.screens.count){
        self.board.subviews=@[];[self text:@"未检测到显示器" x:18 y:22 w:200 size:15 bold:YES];
        [self button:@"重新检测" action:@selector(refresh:) x:210 y:18 w:90];
        [self button:@"退出" action:@selector(quit:) x:310 y:18 w:60];return;
    }
    Screen *d=self.screens[self.selected];
    int rows=1+(d.contrast>=0)+(d.volume>=0)+![d.method isEqual:@"软件"];
    int height=296+70*(int)self.screens.count+30*rows;
    self.board.subviews=@[];
    self.board.frame=NSMakeRect(0,0,394,height);
    self.pop.contentSize=self.board.frame.size;
    [self text:@"Luma" x:20 y:16 w:100 size:21 bold:YES];
    [self button:@"识别屏幕" action:@selector(identify:) x:199 y:16 w:76];
    [self button:self.linked?@"✓ 亮度联动":@"亮度联动" action:@selector(link:) x:278 y:16 w:96].state=self.linked;
    [self text:self.note?:fmt(@"%lu 块显示器  ·  按桌面从左至右排列",(unsigned long)self.screens.count) x:21 y:45 w:356 size:11 bold:NO];
    int y=71,i=0;
    for(Screen *item in self.screens){
        BOOL chosen=i==self.selected;
        [self box:NSMakeRect(13,y,368,64) color:chosen?[blue() colorWithAlphaComponent:.115]:[NSColor.labelColor colorWithAlphaComponent:.045]];
        NSButton *b=[self button:fmt(@" %d    %@%@",i+1,item.name,CGDisplayIsMain(item.did)?@"   ·   主屏":@"") action:@selector(pick:) x:23 y:y+4 w:248];
        b.tag=i;b.alignment=NSTextAlignmentLeft;b.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        b.contentTintColor=chosen?blue():NSColor.labelColor;
        b.image=[NSImage imageWithSystemSymbolName:CGDisplayIsBuiltin(item.did)?@"laptopcomputer":@"display" accessibilityDescription:nil];b.imagePosition=NSImageLeft;
        b.toolTip=@"点击调整此屏幕的显示模式与滤镜";
        NSButton *method=[self button:fmt(@"%@  %@",item.method,chosen?@"⌄":@"›") action:@selector(pick:) x:283 y:y+4 w:84];
        method.tag=i;method.alignment=NSTextAlignmentRight;method.contentTintColor=chosen?blue():NSColor.secondaryLabelColor;
        [self slider:@"luminance" title:@"亮度" val:item.light index:i y:y+32];
        y+=70;i++;
    }
    y+=8;
    [self text:fmt(@"%ld   %@   /   显示设置",self.selected+1,d.name) x:22 y:y w:265 size:13 bold:YES];
    [self button:@"清除全部滤镜" action:@selector(reset:) x:275 y:y-5 w:103];
    y+=27;
    [self box:NSMakeRect(13,y,368,52+rows*30) color:[NSColor.labelColor colorWithAlphaComponent:.045]];
    [self text:@"显示模式" x:27 y:y+14 w:80 size:12 bold:NO];[self modes:d at:y+8];y+=44;
    if(d.contrast>=0){[self slider:@"contrast" title:@"对比度" val:d.contrast index:self.selected y:y];y+=30;}
    if(d.volume>=0){[self slider:@"volume" title:@"音量" val:d.volume index:self.selected y:y];y+=30;}
    [self slider:@"warm" title:@"暖色滤镜" val:d.warm index:self.selected y:y];y+=30;
    if(![d.method isEqual:@"软件"]){[self slider:@"shade" title:@"额外调暗" val:d.shade index:self.selected y:y];y+=30;}
    y+=21;
    for(int n=0;n<2;n++){
        int x=13+188*n;
        [self box:NSMakeRect(x,y,180,37) color:[NSColor.labelColor colorWithAlphaComponent:.05]];
        NSButton *apply=[self button:n?@"☾   夜间":@"☀   日间" action:@selector(load:) x:x+4 y:y+5 w:96];
        apply.tag=n;apply.enabled=[prefs dictionaryForKey:fmt(@"slot%d",n)]!=nil;
        apply.toolTip=apply.enabled?@"应用已保存的各屏参数":@"先点击保存记录当前参数";
        NSButton *save=[self button:apply.enabled?@"更新":@"保存" action:@selector(save:) x:x+112 y:y+5 w:60];save.tag=n;
        save.toolTip=@"保存全部屏幕的亮度、对比度与滤镜";
    }
    y+=47;
    NSButton *key=[NSButton checkboxWithTitle:@"⌃⌥ ↑ / ↓   调整所有屏幕亮度" target:self action:@selector(keys:)];
    key.frame=NSMakeRect(21,y,270,24);key.font=[NSFont systemFontOfSize:12];key.state=[prefs boolForKey:@"keys"];[self.board addSubview:key];
    [self button:@"重新读取" action:@selector(refresh:) x:290 y:y w:85];
    y+=34;
    [self box:NSMakeRect(18,y,358,1) color:NSColor.separatorColor];
    [self button:@"系统显示设置…" action:@selector(system:) x:13 y:y+8 w:112];
    [self button:@"退出 Luma" action:@selector(quit:) x:286 y:y+8 w:94].contentTintColor=NSColor.secondaryLabelColor;
}
@end
int main(int argc,const char **argv){
    @autoreleasepool{
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        Controller *controller=[Controller new];app.delegate=controller;[app run];
    }return 0;
}
