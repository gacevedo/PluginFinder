#include "QuestionField.h"
#import <AppKit/AppKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <juce_core/native/juce_ObjCHelpers_mac.h>

namespace
{
NSString* toNSString (const juce::String& text) { return @(text.toRawUTF8()); }

/** Keeps the usual editing shortcuts while the field has the focus, in hosts that offer keys to views first.
    REAPER doesn't, unless its "Send all keyboard input to plug-in" is on: see ReaperKeys. */
struct FieldClass : public juce::ObjCClass<NSTextField>
{
    FieldClass() : ObjCClass ("PluginFinderField_")
    {
        addMethod (@selector (performKeyEquivalent:), [] (id self, SEL, NSEvent* event) -> BOOL
        {
            if (edit (static_cast<NSTextField*> (self), event))
                return YES;
            return sendSuperclassMessage<BOOL> (self, @selector (performKeyEquivalent:), event);
        });
        registerClass();
    }

    static bool edit (NSTextField* field, NSEvent* event)
    {
        // The field's editor has the focus, not the field.
        auto* editor = static_cast<NSTextView*> (field.currentEditor);
        if (editor == nil || field.window.firstResponder != editor || event.type != NSEventTypeKeyDown)
            return false;

        const auto modifiers = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift
                                                      | NSEventModifierFlagOption | NSEventModifierFlagControl);
        if ((modifiers & NSEventModifierFlagCommand) == 0)
            return false;

        const unichar key = event.charactersIgnoringModifiers.length > 0 ? [event.charactersIgnoringModifiers.lowercaseString characterAtIndex:0] : 0;
        if (key == NSLeftArrowFunctionKey || key == NSRightArrowFunctionKey || key == NSUpArrowFunctionKey
            || key == NSDownArrowFunctionKey || key == NSDeleteCharacter)
        {
            [editor interpretKeyEvents:@[event]];
            return true;
        }

        auto* undo = editor.undoManager;
        if (modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && key == 'z')
        {
            [undo redo];
            return true;
        }
        if (modifiers != NSEventModifierFlagCommand)
            return false; // the host's

        switch (key)
        {
            case 'a': [editor selectAll:nil]; return true;
            case 'c': [editor copy:nil];      return true;
            case 'x': [editor cut:nil];       return true;
            case 'v': [editor paste:nil];     return true;
            case 'z': [undo undo];            return true;
            default:                          return false; // the host's: ⌘S still saves
        }
    }
};

/** While a field exists, sees each key before REAPER's own windows do, which would otherwise select every plugin in
    the chain on ⌘A and cut the plugin on ⌘X. Declared as in REAPER's reaper_plugin.h. */
struct ReaperKeys
{
    struct Accelerator
    {
        int (*translate) (void* message, Accelerator*);
        bool isLocal;
        void* user;
    };

    static inline int (*pluginRegister) (const char*, void*) = nullptr;
    static inline std::vector<NSTextField*> fields; // message thread only

    static void add (NSTextField* field)
    {
        fields.push_back (field);
        if (fields.size() == 1 && pluginRegister != nullptr)
            pluginRegister ("<accelerator", &accelerator);
    }

    static void remove (NSTextField* field)
    {
        std::erase (fields, field);
        if (fields.empty() && pluginRegister != nullptr)
            pluginRegister ("-accelerator", &accelerator);
    }

    /** 1 takes the key, 0 leaves it to REAPER. */
    static int translate (void*, Accelerator*)
    {
        auto* event = NSApp.currentEvent;
        for (auto* field : fields)
            if (event != nil && FieldClass::edit (field, event))
                return 1;
        return 0;
    }

    static inline Accelerator accelerator { translate, true, nullptr };
};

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
            if (command == @selector (insertNewline:) && owner->onReturnKey != nullptr)
                owner->onReturnKey ((NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) != 0);
            else if (command == @selector (cancelOperation:) && owner->onEscapeKey != nullptr)
                owner->onEscapeKey();
            else if ((command == @selector (moveUp:) || command == @selector (moveDown:)) && owner->onArrowKey != nullptr)
                owner->onArrowKey (command == @selector (moveUp:) ? -1 : 1);
            else
                return NO;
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

    static FieldClass fieldClass;
    native->field = [fieldClass.createInstance() initWithFrame:NSMakeRect (0, 0, 200, 24)];
    native->field.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    native->field.font = [NSFont systemFontOfSize:14];
    native->field.bezelStyle = NSTextFieldRoundedBezel;
    native->field.controlSize = NSControlSizeLarge;
    native->field.usesSingleLineMode = YES;
    native->field.cell.scrollable = YES;
    native->field.accessibilityLabel = @"Question";
    native->field.delegate = (id<NSTextFieldDelegate>) native->delegate;
    setView (native->field);
    ReaperKeys::add (native->field);
    juce::Desktop::getInstance().addGlobalMouseListener (this);
}

QuestionField::~QuestionField()
{
    juce::Desktop::getInstance().removeGlobalMouseListener (this);
    ReaperKeys::remove (native->field);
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

void QuestionField::setReaperRegister (void* pluginRegister)
{
    if (ReaperKeys::pluginRegister == nullptr)
        ReaperKeys::pluginRegister = reinterpret_cast<int (*) (const char*, void*)> (pluginRegister);
}

/** The text editor makes the pointer an I-beam without JUCE knowing, so JUCE wouldn't change it back. Nor can the field
    count on hearing that the pointer left: the editor can keep the mouse moves over it to itself. */
void QuestionField::restorePointer (const juce::MouseEvent& e)
{
    if (dynamic_cast<QuestionField*> (e.eventComponent) == nullptr && NSCursor.currentCursor == NSCursor.IBeamCursor)
        juce::Desktop::getInstance().getMainMouseSource().forceMouseCursorUpdate();
}

void QuestionField::focus() { [native->field.window makeFirstResponder:native->field]; }

void QuestionField::focusAtEnd()
{
    focus();
    native->field.currentEditor.selectedRange = NSMakeRange (native->field.stringValue.length, 0);
}

bool QuestionField::hasFocus() const { return native->field.currentEditor != nil; }
