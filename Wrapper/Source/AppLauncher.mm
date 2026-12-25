#include "AppLauncher.h"
#import <AppKit/AppKit.h>

bool openPluginFinderApp()
{
    NSURL* app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.gabrielacevedo.pluginfinder"];
    if (app == nil)
        return false;

    // The app lives in the menu bar: the DAW stays in front.
    auto* configuration = [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = NO;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:app configuration:configuration completionHandler:nil];
    return true;
}
