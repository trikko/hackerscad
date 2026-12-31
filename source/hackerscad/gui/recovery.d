/// Changes not saved, kept aside while one works, so that a crash, a power cut
/// or the end of the session does not take them: each window writes its own
/// file, removed once the changes are saved or knowingly given up. What a
/// window that is gone left is offered by the next one that opens.
module hackerscad.gui.recovery;

import std.path : buildPath;
import std.stdio : File;

/// A model kept aside.
struct Kept
{
    string path;     /// the model's file; its place and name when it has none yet
    bool noFile;     /// never saved
    string code;
    string when;     /// date and time, as shown
    private string file;
    private File lock;

    /// Done with: recovered or given up.
    void forget()
    {
        drop(file, lock);
    }

    /// Not now: the next window offers it again.
    void leave()
    {
        try
            lock.close();
        catch (Exception)
        {
        }
    }
}

/// Where they are kept.
string recoveryDir()
{
    import hackerscad.gui.crashlog : logDir;
    return buildPath(logDir(), "unsaved");
}

/// What one window keeps aside. A lock held on a file next to it tells the
/// window is alive: the system lets it go when the program ends, however it does.
final class Recovery
{
    private string file;
    private File lock;
    private ulong written;   /// the revision of the code written (0: none)

    /// The model as it is now: written when it has changes not saved and is not the one written
    /// already, removed when it has none.
    void keep(bool unsaved, ulong revision, string path, bool noFile, lazy string code)
    {
        if (!unsaved)
            return clear();
        if (revision == written && file.length)
            return;
        import djson : JSOB;
        import hackerscad.tool.files : writeWhole;
        import std.conv : text;
        import std.datetime.systime : Clock;
        import std.file : mkdirRecurse;
        import std.process : thisProcessID;
        try
        {
            if (file.length == 0)
            {
                mkdirRecurse(recoveryDir());
                auto name = buildPath(recoveryDir(), text(thisProcessID, "-", Clock.currStdTime, ".json"));
                lock = File(name ~ ".lock", "w");
                lock.tryLock();
                file = name;
            }
            immutable now = Clock.currTime;
            import std.format : format;
            writeWhole(file, JSOB("path", path, "no_file", noFile, "when", format("%d-%02d-%02d %02d:%02d", now.year,
                now.month, now.day, now.hour, now.minute), "code", code).toJSON() ~ "\n");
            written = revision;
        }
        catch (Exception)
        {
            // no room or no right to write there: nothing is kept, the window goes on
        }
    }

    /// Nothing to keep: saved, or given up.
    void clear()
    {
        if (file.length)
            drop(file, lock);
        file = null;
        written = 0;
    }
}

/// The newest model left by a window that is gone (code is null when there is
/// none). It is this window's until forget() or leave().
Kept abandoned()
{
    import djson : parseJSONComplete;
    import std.algorithm : sort;
    import std.array : array;
    import std.file : dirEntries, exists, readText, SpanMode;
    try
    {
        if (!exists(recoveryDir()))
            return Kept.init;
        foreach (e; dirEntries(recoveryDir(), "*.json", SpanMode.shallow).array
            .sort!((a, b) => a.timeLastModified > b.timeLastModified))
        {
            try
            {
                auto lock = File(e.name ~ ".lock", "a");
                if (!lock.tryLock())
                    continue;   // its window is open
                auto j = parseJSONComplete(readText(e.name));
                Kept k;
                k.path = j["path"].get!string;
                k.noFile = j["no_file"].get!bool;
                k.when = j["when"].get!string;
                k.code = j["code"].get!string;
                k.file = e.name;
                k.lock = lock;
                return k;
            }
            catch (Exception)
            {
                // one that cannot be read is left where it is
            }
        }
    }
    catch (Exception)
    {
    }
    return Kept.init;
}

private void drop(string file, ref File lock)
{
    import std.file : remove;
    foreach (f; [file, file ~ ".lock"])
    {
        // on Windows a file open cannot be removed: the lock's is closed before it goes
        try
        {
            if (f != file)
                lock.close();
            remove(f);
        }
        catch (Exception)
        {
        }
    }
}

version (linux) unittest
{
    import std.conv : text;
    import std.file : exists, rmdirRecurse, tempDir;
    import std.process : environment, thisProcessID;
    auto saved = environment.get("XDG_STATE_HOME");
    auto dir = buildPath(tempDir, text("hcad-recovery-", thisProcessID));
    environment["XDG_STATE_HOME"] = dir;
    scope (exit)
    {
        if (saved is null)
            environment.remove("XDG_STATE_HOME");
        else
            environment["XDG_STATE_HOME"] = saved;
        if (exists(dir))
            rmdirRecurse(dir);
    }
    assert(abandoned().code is null);
    auto r = new Recovery;
    r.keep(false, 1, "/a.hcad", false, "x");
    assert(abandoned().code is null);
    // kept, found as it was, and gone once forgotten (the lock is no bar to the process that holds it)
    r.keep(true, 2, "/a.hcad", false, "perché \"x\"\n");
    r.keep(true, 2, "/a.hcad", false, "not written: the same revision");
    auto k = abandoned();
    assert(k.path == "/a.hcad" && !k.noFile && k.code == "perché \"x\"\n");
    k.forget();
    assert(abandoned().code is null);
    // saved: nothing left
    r = new Recovery;
    r.keep(true, 3, "/b.hcad", true, "b");
    assert(abandoned().code == "b");
    r.keep(false, 4, "/b.hcad", true, "b");
    assert(abandoned().code is null);
}
