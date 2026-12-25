#include "AppConnection.h"

#include <cerrno>
#include <poll.h>
#include <pwd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

namespace
{
constexpr size_t maxLineBytes = 1024 * 1024;

juce::String json (std::initializer_list<std::pair<const char*, juce::var>> values)
{
    auto* object = new juce::DynamicObject();
    for (auto& [key, value] : values)
        object->setProperty (key, value);
    return juce::JSON::toString (juce::var (object), true);
}
}

/** From the user record: a host's HOME can point into a container. */
juce::String AppConnection::standardPath()
{
    auto* user = getpwuid (getuid());
    return juce::String::fromUTF8 (user != nullptr ? user->pw_dir : "")
         + "/Library/Application Support/PluginFinder/wrapper.sock";
}

AppConnection::AppConnection (juce::String socketPath)
    : juce::Thread ("PluginFinder connection"), path (std::move (socketPath)) {}

AppConnection::~AppConnection()
{
    signalThreadShouldExit();
    wake.signal();
    stopThread (4000);
}

void AppConnection::start()
{
    if (! isThreadRunning())
        startThread (juce::Thread::Priority::low);
}

AppConnection::State AppConnection::getState() const
{
    const juce::ScopedLock guard (lock);
    return state;
}

template <typename Change> void AppConnection::update (Change&& change)
{
    {
        const juce::ScopedLock guard (lock);
        change (state);
    }
    sendChangeMessage();
}

void AppConnection::ask (const juce::String& text)
{
    const auto question = text.trim();
    if (question.isEmpty())
        return;

    update ([&] (State& s)
    {
        if (s.link != Link::ready)
            return;
        s = {};
        s.link = Link::ready;
        s.running = true;
        s.question = question;
        // A new id: whatever still arrives for the previous question is ignored.
        outgoing.add (json ({ { "type", "ask" }, { "id", ++lastId }, { "question", question } }));
    });
}

void AppConnection::cancel()
{
    const juce::ScopedLock guard (lock);
    if (state.running)
        outgoing.add (json ({ { "type", "cancel" } }));
}

void AppConnection::clear()
{
    cancel();
    update ([] (State& s)
    {
        // No longer running, so whatever still arrives for the question is ignored.
        const auto link = s.link;
        s = {};
        s.link = link;
    });
}

void AppConnection::run()
{
    while (! threadShouldExit())
    {
        const auto descriptor = connectToApp();

        if (descriptor >= 0)
        {
            serve (descriptor);
            ::close (descriptor);
        }

        if (threadShouldExit())
            return;

        update ([this] (State& s)
        {
            outgoing.clear();
            if (s.link == Link::connecting || s.link == Link::ready)
                s.link = Link::notRunning;
            if (std::exchange (s.running, false))
                s.error = "PluginFinder quit before it finished answering.";
        });
        wake.wait (2000);
    }
}

int AppConnection::connectToApp() const
{
    sockaddr_un address {};
    address.sun_family = AF_UNIX;
    if (path.getNumBytesAsUTF8() >= sizeof (address.sun_path))
        return -1;
    path.copyToUTF8 (address.sun_path, sizeof (address.sun_path));

    const auto descriptor = ::socket (AF_UNIX, SOCK_STREAM, 0);
    if (descriptor < 0)
        return -1;

    int on = 1;
    ::setsockopt (descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof (on));
    timeval limit { 2, 0 };
    ::setsockopt (descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof (limit));

    if (::connect (descriptor, reinterpret_cast<const sockaddr*> (&address), sizeof (address)) == 0)
        return descriptor;

    ::close (descriptor);
    return -1;
}

void AppConnection::serve (int descriptor)
{
    if (! sendLine (descriptor, json ({ { "type", "hello" }, { "version", protocolVersion } })))
        return;

    std::string pending;

    while (! threadShouldExit())
    {
        juce::StringArray lines;
        {
            const juce::ScopedLock guard (lock);
            lines.swapWith (outgoing);
        }
        for (auto& line : lines)
            if (! sendLine (descriptor, line))
                return;

        // Short waits, so a new question goes out promptly.
        pollfd ready { descriptor, POLLIN, 0 };
        const auto count = ::poll (&ready, 1, 50);
        if (count < 0 && errno != EINTR)
            return;
        if (count <= 0)
            continue;

        char bytes[4096];
        const auto got = ::read (descriptor, bytes, sizeof (bytes));
        if (got < 0 && errno == EINTR)
            continue;
        if (got <= 0)
            return;

        pending.append (bytes, static_cast<size_t> (got));
        for (size_t end; (end = pending.find ('\n')) != std::string::npos;)
        {
            receive (juce::String::fromUTF8 (pending.data(), static_cast<int> (end)));
            pending.erase (0, end + 1);
        }
        if (pending.size() > maxLineBytes)
            return;
    }
}

bool AppConnection::sendLine (int descriptor, const juce::String& line)
{
    const auto text = (line + "\n").toStdString();
    for (size_t sent = 0; sent < text.size();)
    {
        const auto count = ::write (descriptor, text.data() + sent, text.size() - sent);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            return false;
        sent += static_cast<size_t> (count);
    }
    return true;
}

void AppConnection::receive (const juce::String& line)
{
    const auto message = juce::JSON::parse (line);
    const auto type = message["type"].toString();

    update ([&] (State& s)
    {
        if (type == "hello")
        {
            const int version = message["version"];
            s.link = version == protocolVersion ? Link::ready
                   : version < protocolVersion  ? Link::updateApp
                                                : Link::updatePlugin;
            return;
        }

        if (! s.running || (message.hasProperty ("id") && (int) message["id"] != lastId))
            return;

        if (type == "results")
        {
            const auto answer = message["answer"];
            s.status = answer["status"].toString();
            s.chain = answer["chain"].toString();
            s.note = answer["note"].toString();
            s.items.clear();
            if (auto* items = answer["items"].getArray())
                for (auto& value : *items)
                {
                    Item item;
                    item.name = value["name"].toString();
                    item.vendor = value["vendor"].toString();
                    item.reason = value["reason"].toString();
                    item.settings = value["settings"].toString();
                    item.installed = value["installed"];
                    if (auto* formats = value["formats"].getArray())
                        for (auto& format : *formats)
                            item.formats.add (format.toString());
                    if (auto* choices = value["load"].getArray())
                        for (auto& choice : *choices)
                            item.load.push_back ({ choice["format"].toString(), choice["id"].toString(), choice["name"].toString() });
                    item.blocked = value["blocked"].toString();
                    if (item.load.empty() && item.blocked.isEmpty())
                        item.blocked = "update the PluginFinder app to load it"; // from before this was sent
                    s.items.push_back (std::move (item));
                }
        }
        else if (type == "done" || type == "failed")
        {
            s.running = false;
            s.answered = type == "done";
            s.status.clear();
            s.error = message["message"].toString();
        }
    });
}
