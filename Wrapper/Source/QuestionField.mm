#include "QuestionField.h"
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <juce_core/native/juce_ObjCHelpers_mac.h>

namespace
{
NSString* toNSString (const juce::String& text) { return @(text.toRawUTF8()); }

/** Made at run time under a unique name: the AU and the VST3 can be loaded in one process, where two
    classes with the same name would clash. */
struct DelegateClass : public juce::ObjCClass<NSObject>
{
    DelegateClass() : ObjCClass ("PluginFinderFieldDelegate_")
    {
        addIvar<QuestionField*> ("owner");
        addMethod (@selector (controlTextDidChange:), [] (id self, SEL, NSNotification*)
        {
            if (auto* owner = juce::getIvar<QuestionField*> (self, "owner"); owner->onTextChange != nullptr)
                owner->onTextChange();
        });
        addMethod (@selector (control:textView:doCommandBySelector:), [] (id self, SEL, NSControl*, NSTextView*, SEL command) -> BOOL
        {
            auto* owner = juce::getIvar<QuestionField*> (self, "owner");
            auto& action = command == @selector (insertNewline:) ? owner->onReturnKey : owner->onEscapeKey;
            if ((command != @selector (insertNewline:) && command != @selector (cancelOperation:)) || action == nullptr)
                return NO;
            action();
            return YES;
        });
        addProtocol (@protocol (NSTextFieldDelegate));
        registerClass();
    }
};
}

struct QuestionField::Native
{
    NSTextField* field = nil;
    id delegate = nil;
    int maxLength = 0;
};

QuestionField::QuestionField (int maxLength) : native (std::make_unique<Native>())
{
    static DelegateClass delegateClass;
    native->maxLength = maxLength;
    native->delegate = delegateClass.createInstance();
    object_setInstanceVariable (native->delegate, "owner", this);

    native->field = [[NSTextField alloc] initWithFrame:NSMakeRect (0, 0, 200, 24)];
    native->field.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    native->field.font = [NSFont systemFontOfSize:14];
    native->field.bezelStyle = NSTextFieldRoundedBezel;
    native->field.controlSize = NSControlSizeLarge;
    native->field.usesSingleLineMode = YES;
    native->field.cell.scrollable = YES;
    native->field.accessibilityLabel = @"Question";
    native->field.delegate = (id<NSTextFieldDelegate>) native->delegate;
    setView (native->field);
}

QuestionField::~QuestionField()
{
    native->field.delegate = nil;
    setView (nullptr);
    [native->field release];
    [native->delegate release];
}

juce::String QuestionField::getText() const
{
    return juce::String::fromUTF8 (native->field.stringValue.UTF8String).substring (0, native->maxLength);
}

void QuestionField::setText (const juce::String& text)
{
    native->field.stringValue = toNSString (text);
}

void QuestionField::setPlaceholder (const juce::String& text)
{
    native->field.placeholderString = toNSString (text);
}

void QuestionField::focus() { [native->field.window makeFirstResponder:native->field]; }
