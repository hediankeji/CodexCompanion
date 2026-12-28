#!/bin/bash
set -eu
cd "$(dirname "$0")"
tool="${OUTPUT_DIR:-$HOME/Applications}/Codex 多账号助手.app/Contents/MacOS/Companion"
"$tool" --test
"$tool" --test-projects
"$tool" --test-fast
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/Probe.app/Contents/MacOS"
echo '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.waiting.CompanionProbe</string><key>CFBundleExecutable</key><string>Probe</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > "$d/Probe.app/Contents/Info.plist"
cat > "$d/test.m" <<'C'
#import <AppKit/AppKit.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/stat.h>
#include <string.h>
@interface Refuse : NSObject <NSApplicationDelegate>
@end
@implementation Refuse
-(NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {return NSTerminateCancel;}
@end
int main(int argc,char**argv){
char *a=getenv("CODEX_HOME"),*b=getenv("CODEX_ELECTRON_USER_DATA_PATH");
if(!a||!b||!strstr(a,"/tmp.")||!strstr(b,"/tmp.")) return 1;
mkdir(a,0700); mkdir(b,0700); [NSApplication sharedApplication];
[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(60,70,280,80) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
window.title=@"本地窗口切换测试"; [window makeKeyAndOrderFront:nil];
if(getenv("REFUSE")) [NSApp setDelegate:[Refuse new]]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_main_queue(),^{exit(0);});[NSApp run];return 0;}
C
clang -framework AppKit "$d/test.m" -o "$d/Probe.app/Contents/MacOS/Probe"
codesign --force -s - "$d/Probe.app"
cp probe.swift "$d/main.swift"; swiftc "$d/main.swift" Switch.swift -o "$d/runner"; "$d/runner" "$d"
