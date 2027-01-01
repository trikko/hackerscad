/// Control channel of the desktop application: a Unix socket (on Windows a
/// TCP port on 127.0.0.1, written in a file) speaking one JSON object per
/// line. `hackerscad` listens; the MCP server and scripts connect.
module hackerscad.tool.guiclient;

import core.time : Duration, MonoTime, seconds;
import std.conv : to;
import std.format : format;
import djson;
import std.path : buildPath;
import std.process : environment;
import std.socket;
import std.string : indexOf;

/// Where each open window has its control channel, named after the window:
/// $XDG_RUNTIME_DIR/hackerscad/NAME.sock (or $TMPDIR/hackerscad-$USER/);
/// on Windows %LOCALAPPDATA%\hackerscad\windows\NAME.port, the file holding the port.
string controlDir()
{
    version (Windows)
        return buildPath(environment.get("LOCALAPPDATA", environment.get("TEMP", ".")), "hackerscad", "windows");
    else
    {
        auto dir = environment.get("XDG_RUNTIME_DIR");
        if (dir.length)
            return buildPath(dir, "hackerscad");
        return buildPath(environment.get("TMPDIR", "/tmp"), "hackerscad-" ~ environment.get("USER", "user"));
    }
}

version (Windows)
    enum controlExtension = ".port";
else
    enum controlExtension = ".sock";

string socketPath(string window) => buildPath(controlDir(), window ~ controlExtension);

/// A socket of the right family for the control channel.
Socket controlSocket()
{
    version (Windows)
        return new Socket(AddressFamily.INET, SocketType.STREAM);
    else
        return new Socket(AddressFamily.UNIX, SocketType.STREAM);
}

/// The address a window listens on (throws if it is not running).
Address controlAddress(string window)
{
    version (Windows)
    {
        import std.file : readText;
        import std.string : strip;
        try
            return new InternetAddress("127.0.0.1", readText(socketPath(window)).strip.to!ushort);
        catch (Exception)
            throw new SocketException("no port file");
    }
    else
        return new UnixAddress(socketPath(window));
}

/// Whether a window with this name is open and answering.
bool windowAlive(string window)
{
    try
    {
        auto probe = controlSocket();
        scope (exit)
            probe.close();
        probe.connect(controlAddress(window));
        return true;
    }
    catch (SocketException)
        return false;
}

/// Whether nothing listens on `window`'s channel any more: the connection is
/// refused. A window that is open but busy still accepts it.
private bool channelGone(string window)
{
    try
    {
        auto probe = controlSocket();
        scope (exit)
            probe.close();
        probe.connect(controlAddress(window));
        return false;
    }
    catch (SocketOSException e)
    {
        version (Windows)
            enum refused = 10061;   // WSAECONNREFUSED
        else
            import core.stdc.errno : refused = ECONNREFUSED;
        return e.errorCode == refused;
    }
    catch (SocketException)
        return false;
}

/// Removes the channels of windows that are gone: a window killed or crashed
/// leaves its file behind, and they piled up. Called when a window starts.
void removeStaleChannels()
{
    import std.file : dirEntries, exists, isDir, remove, SpanMode;
    import std.path : baseName, stripExtension;
    auto dir = controlDir();
    if (!exists(dir) || !isDir(dir))
        return;
    foreach (e; dirEntries(dir, "*" ~ controlExtension, SpanMode.shallow))
        if (channelGone(e.name.baseName.stripExtension))
            try
                remove(e.name);
            catch (Exception)
            {
            }
}

/// Names of the open windows, sorted.
string[] openWindows()
{
    import std.algorithm : filter, map, sort;
    import std.array : array;
    import std.file : dirEntries, exists, isDir, SpanMode;
    import std.path : baseName, extension, stripExtension;
    auto dir = controlDir();
    if (!exists(dir) || !isDir(dir))
        return null;
    auto names = dirEntries(dir, "*" ~ controlExtension, SpanMode.shallow)
        .map!(e => e.name.baseName.stripExtension)
        .filter!windowAlive
        .array;
    names.sort();
    return names;
}

/// A window name as the user may type it: lower case, words joined by '-'.
/// Returns null if nothing usable is left.
string normalizeWindowName(string s)
{
    import std.ascii : isAlphaNum, toLower;
    char[] r;
    foreach (char c; s)
    {
        if (c < 0x80 && isAlphaNum(c))
            r ~= toLower(c);
        else if (r.length && r[$ - 1] != '-')
            r ~= '-';
    }
    while (r.length && r[$ - 1] == '-')
        r = r[0 .. $ - 1];
    return r.length > 40 ? r[0 .. 40].idup : r.idup;
}

/// A random name easy to say to an agent, such as "blue-otter".
string randomWindowName()
{
    import std.random : choice;
    static immutable adjectives = ["amber", "blue", "brave", "bright", "calm", "clever", "coral", "crimson",
        "eager", "fuzzy", "gentle", "golden", "green", "happy", "jolly", "keen", "lively", "lucky", "mellow",
        "misty", "noble", "olive", "plum", "proud", "quick", "quiet", "rapid", "rusty", "silver", "sunny",
        "swift", "tidy", "violet", "witty", "young", "zesty"];
    static immutable nouns = ["badger", "beaver", "bison", "comet", "crane", "falcon", "ferret", "fox", "gecko",
        "harbor", "heron", "koala", "lantern", "lemur", "lynx", "maple", "meadow", "moose", "otter", "owl",
        "panda", "pebble", "pine", "puffin", "quokka", "raven", "river", "robin", "salmon", "spruce", "tiger",
        "walrus", "willow", "wombat", "yak", "zebra"];
    return choice(adjectives) ~ "-" ~ choice(nouns);
}

/// Who sends the requests, told to the window with each (its AI menu shows it): the agent's name and
/// version as it gave them to the MCP server ("codex 0.48"), set there; empty for the command line.
__gshared string guiClient;

/// Sends all of `data`: a signal (the garbage collector's stop the threads
/// with one) can end send() with part of it gone, and a long answer arrived
/// cut short. False when the other side is gone.
bool sendAll(Socket s, const(char)[] data)
{
    while (data.length)
    {
        immutable n = s.send(data);
        if (n == Socket.ERROR)
        {
            version (Posix)
            {
                import core.stdc.errno : EINTR, errno;
                if (errno == EINTR)
                    continue;
            }
            return false;
        }
        data = data[n .. $];
    }
    return true;
}

/// Reads up to the first newline into `line` (kept from one call to the next
/// when the wait for it ran out: see SocketOption.RCVTIMEO).
enum Received { line, timedOut, closed }

/// ditto
Received receiveLine(Socket s, ref char[] buf, out const(char)[] line)
{
    char[16_384] chunk = void;
    while (true)
    {
        immutable n = s.receive(chunk[]);
        if (n == Socket.ERROR && wouldHaveBlocked())
            return Received.timedOut;
        if (n <= 0)
            return Received.closed;
        // only what is new is searched
        immutable at = chunk[0 .. n].indexOf('\n');
        if (at >= 0)
        {
            buf ~= chunk[0 .. at];
            line = buf;
            return Received.line;
        }
        buf ~= chunk[0 .. n];
    }
}

/// How long a request to a window may take in all while the window answers
/// that it is at work: as an evaluation's (HCAD_MCP_TIMEOUT, in seconds,
/// default 15 minutes, 0 for no limit).
private Duration requestLimit()
{
    try
        return environment.get("HCAD_MCP_TIMEOUT", "900").to!long.seconds;
    catch (Exception)
        return 900.seconds;
}

/// Whether the window answers at once, whatever it is evaluating.
private bool answersNow(string window)
{
    try
    {
        auto s = controlSocket();
        scope (exit)
            s.close();
        s.connect(controlAddress(window));
        s.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, 10.seconds);
        char[] buf;
        const(char)[] line;
        return sendAll(s, `{"method":"state","params":{"now":true,"only":["evaluating"]}}` ~ "\n")
            && receiveLine(s, buf, line) == Received.line;
    }
    catch (SocketException)
        return false;
}

/// Sends {"method": …, "params": …} to a window and returns the "result"
/// member. Without a name, the only open window; with several, an error
/// that lists them. A window silent for `patience` is asked whether it is
/// there: at work on a long evaluation it is waited for.
JValue guiRequest(string window, string method, JValue params, Duration patience = 60.seconds)
{
    import std.array : join;
    import std.algorithm : canFind;
    enum notRunning = "hackerscad is not running: open a window with hcad_gui_launch (or the user starts it "
        ~ "with `hackerscad model.hcad`)";
    auto open = openWindows();
    if (window.length == 0)
    {
        if (open.length == 0)
            throw new Exception(notRunning);
        if (open.length > 1)
            throw new Exception(format("%s hackerscad windows are open (%s): say which one with 'window', "
                ~ "or ask the user (the name is in the header bar of each window)", open.length, open.join(", ")));
        window = open[0];
    }
    else if (!open.canFind(window))
        throw new Exception(open.length
            ? format("no hackerscad window named '%s'; open: %s", window, open.join(", "))
            : notRunning);

    auto sock = controlSocket();
    scope (exit)
        sock.close();
    try
        sock.connect(controlAddress(window));
    catch (SocketException)
        throw new Exception(format("the hackerscad window '%s' does not answer", window));
    sock.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, patience);

    JValue req = JSOB("method", method);
    req["params"] = params;
    if (guiClient.length)
        req["client"] = guiClient;
    auto line = req.toJSON() ~ "\n";
    if (!sendAll(sock, line))
        throw new Exception("no answer from hackerscad");

    char[] buf;
    const(char)[] answer;
    immutable start = MonoTime.currTime, limit = requestLimit();
    for (Received got; (got = receiveLine(sock, buf, answer)) != Received.line;)
    {
        if (got == Received.closed)
            throw new Exception("no answer from hackerscad");
        if (!answersNow(window))
            throw new Exception(format("the hackerscad window '%s' does not answer", window));
        if (limit > Duration.zero && MonoTime.currTime - start > limit)
            throw new Exception(format("the hackerscad window '%s' is still evaluating the model: what was asked is done, "
                ~ "its result is not there yet; hcad_gui_state with now: true tells how far it is, hcad_gui_stop stops it",
                window));
    }
    auto resp = parseJSONComplete(answer);
    if (auto e = resp.getPtr("error"))
    {
        // a window started before its program was updated lacks the newest tools
        if (e.get!string == "unknown method: " ~ method)
            throw new Exception(format("the hackerscad window '%s' runs an older version without '%s': ask the user "
                ~ "to restart it", window, method));
        throw new Exception(e.get!string);
    }
    return resp["result"];
}

/// JSON parameter values → .hcad expressions: numbers are in the model
/// unit, strings are expressions, booleans are booleans.
string[string] toOverrides(JValue params)
{
    string[string] r;
    if (!params.isObject)
        return r;
    foreach (string name, v; params)
    {
        if (v.isString)
            r[name] = v.get!string;
        else if (v.isNumber)
        {
            // a whole number as it is, others to ten digits
            immutable x = v.get!double;
            r[name] = x >= -9.2e18 && x <= 9.2e18 && x == cast(long) x ? (cast(long) x).to!string
                : format("%.10g", x);
        }
        else if (v.isBool)
            r[name] = v.get!bool ? "true" : "false";
        else
            throw new Exception(format("parameter '%s': unsupported value %s", name, v));
    }
    return r;
}

unittest
{
    auto o = toOverrides(parseJSONComplete(`{"w": 80, "h": "2.5.cm", "f": 1.5, "b": true}`));
    assert(o["w"] == "80" && o["h"] == "2.5.cm" && o["f"] == "1.5" && o["b"] == "true");

    assert(normalizeWindowName("  Benchy Hull! v2 ") == "benchy-hull-v2");
    assert(normalizeWindowName("***") is null);
    foreach (i; 0 .. 20)
    {
        auto n = randomWindowName();
        assert(normalizeWindowName(n) == n);
    }
}

version (Posix) unittest
{
    // the file of a window that is gone goes away; a live window's stays
    import std.file : exists, mkdirRecurse, rmdirRecurse, tempDir;
    import std.conv : text;
    import std.process : thisProcessID;
    auto saved = environment.get("XDG_RUNTIME_DIR");
    auto dir = buildPath(tempDir, text("hcad-stale-", thisProcessID));
    environment["XDG_RUNTIME_DIR"] = dir;
    scope (exit)
    {
        if (saved is null)
            environment.remove("XDG_RUNTIME_DIR");
        else
            environment["XDG_RUNTIME_DIR"] = saved;
        rmdirRecurse(dir);
    }
    mkdirRecurse(controlDir());
    auto dead = controlSocket();
    dead.bind(new UnixAddress(socketPath("dead-window")));
    dead.close();
    auto live = controlSocket();
    live.bind(new UnixAddress(socketPath("live-window")));
    live.listen(1);
    scope (exit)
        live.close();
    assert(exists(socketPath("dead-window")));
    removeStaleChannels();
    assert(!exists(socketPath("dead-window")));
    assert(exists(socketPath("live-window")));
}

unittest
{
    // a long answer arrives whole, though the collector stops the threads while it is sent
    import core.atomic : atomicLoad, atomicStore;
    import core.memory : GC;
    import core.thread : Thread;
    import core.time : msecs, usecs;
    auto pair = socketPair();
    auto data = new char[](1_000_000);
    data[] = 'a';
    data[$ - 1] = '\n';
    shared bool over;
    bool sent;
    auto sender = new Thread({ sent = sendAll(pair[0], data); });
    auto collector = new Thread({
        while (!atomicLoad(over))
        {
            GC.collect();
            Thread.sleep(200.usecs);
        }
    });
    collector.start();
    sender.start();
    char[] buf;
    const(char)[] line;
    immutable got = receiveLine(pair[1], buf, line);
    // closed here first: a sender still at it ends
    pair[1].close();
    sender.join();
    atomicStore(over, true);
    collector.join();
    pair[0].close();
    assert(sent && got == Received.line && line.length == data.length - 1);
}

version (Posix) unittest
{
    // a window at work longer than the patience is waited for, one that answers nothing is not
    import core.atomic : atomicLoad, atomicStore;
    import core.thread : Thread;
    import core.time : msecs;
    import std.algorithm : canFind;
    import std.conv : text;
    import std.exception : collectException;
    import std.file : mkdirRecurse, rmdirRecurse, tempDir;
    import std.process : thisProcessID;
    auto saved = environment.get("XDG_RUNTIME_DIR");
    auto dir = buildPath(tempDir, text("hcad-wait-", thisProcessID));
    environment["XDG_RUNTIME_DIR"] = dir;
    scope (exit)
    {
        if (saved is null)
            environment.remove("XDG_RUNTIME_DIR");
        else
            environment["XDG_RUNTIME_DIR"] = saved;
        rmdirRecurse(dir);
    }
    mkdirRecurse(controlDir());
    auto listener = controlSocket();
    listener.bind(new UnixAddress(socketPath("slow")));
    listener.listen(4);
    shared bool stop;
    void serve(Socket c)
    {
        new Thread({
            scope (exit)
                c.close();
            char[] buf;
            const(char)[] line;
            if (receiveLine(c, buf, line) != Received.line)
                return;
            if (!line.canFind(`"now"`))
                Thread.sleep(400.msecs);
            sendAll(c, `{"result":{"n":7}}` ~ "\n");
        }).start();
    }
    auto server = new Thread({
        auto set = new SocketSet;
        while (!atomicLoad(stop))
        {
            set.reset();
            set.add(listener);
            if (Socket.select(set, null, null, 50.msecs) <= 0)
                continue;
            // on macOS accept throws when the client has already gone, as windowAlive's has
            try
                serve(listener.accept());
            catch (SocketException)
                continue;
        }
    });
    server.start();
    scope (exit)
    {
        atomicStore(stop, true);
        server.join();
        listener.close();
    }
    assert(guiRequest("slow", "edit", JSOB(), 100.msecs)["n"].get!int == 7);
}
