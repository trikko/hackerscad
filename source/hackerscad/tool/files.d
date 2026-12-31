/// Models' files read and written with care: a save that fails halfway
/// leaves the file as it was.
module hackerscad.tool.files;

/// Writes `data` to `path` whole or not at all: into a new file next to it,
/// then put in its place. Written over directly, a full disk or a crash
/// halfway left the model cut short. A link stays one (what it points at is
/// written) and the file keeps its permissions. Written over directly all the
/// same where a new file would not be the old one: another name of it (a hard
/// link), another owner, a folder that takes no new files.
void writeWhole(string path, const(void)[] data)
{
    import std.conv : text;
    import std.file : exists, getAttributes, remove, rename, setAttributes, write;
    import std.path : baseName, buildPath, dirName;
    import std.process : thisProcessID;
    import std.stdio : File;

    immutable target = linked(path);
    immutable there = exists(target);
    if (there && !replaceable(target))
        return write(target, data);
    immutable fresh = buildPath(dirName(target), text(".", baseName(target), ".", thisProcessID, ".tmp"));
    File f;
    try
        f = File(fresh, "wb");
    catch (Exception)
        return write(target, data);
    scope (failure)
        try
            remove(fresh);
        catch (Exception)
        {
        }
    {
        scope (failure)
            try
                f.close();
            catch (Exception)
            {
            }
        f.rawWrite(cast(const(ubyte)[]) data);
        f.flush();
        f.sync();   // on the disk before it takes the old one's place
        f.close();
    }
    if (there)
        setAttributes(fresh, getAttributes(target));
    rename(fresh, target);
}

/// The file `path` stands for: itself, or what it links to.
private string linked(string path)
{
    version (Posix)
    {
        import std.file : exists, isSymlink, readLink;
        import std.path : absolutePath, buildPath, dirName;
        foreach (_; 0 .. 32)
        {
            bool link;
            try
                link = isSymlink(path);
            catch (Exception)
            {
            }
            if (!link)
                break;
            path = buildPath(dirName(absolutePath(path)), readLink(path));
        }
    }
    return path;
}

/// Whether a new file can take the place of `path` with nobody noticing.
private bool replaceable(string path)
{
    version (Posix)
    {
        import core.sys.posix.sys.stat : S_ISREG, stat, stat_t;
        import core.sys.posix.unistd : access, geteuid, W_OK;
        import std.string : toStringz;
        stat_t s;
        // one not writable is left to fail, as it did
        return stat(path.toStringz, &s) == 0 && S_ISREG(s.st_mode) && s.st_nlink == 1 && s.st_uid == geteuid()
            && access(path.toStringz, W_OK) == 0;
    }
    else
    {
        import std.file : getAttributes;
        return (getAttributes(path) & 1) == 0;   // read only: left to fail
    }
}

unittest
{
    import std.array : array;
    import std.conv : text;
    import std.exception : assertThrown;
    import std.file : dirEntries, exists, mkdirRecurse, readText, rmdirRecurse, SpanMode, tempDir;
    import std.path : buildPath;
    import std.process : thisProcessID;

    auto dir = buildPath(tempDir, text("hcad-files-", thisProcessID));
    mkdirRecurse(dir);
    scope (exit)
        rmdirRecurse(dir);
    auto model = buildPath(dir, "a.hcad");

    // written new, then over; nothing else left in the folder
    writeWhole(model, "one");
    writeWhole(model, "two");
    assert(readText(model) == "two" && dirEntries(dir, SpanMode.shallow).array.length == 1);
    assertThrown(writeWhole(buildPath(dir, "none", "a.hcad"), "x"));

    version (Posix)
    {
        import core.sys.posix.signal : SIG_IGN, SIGXFSZ, signal;
        import core.sys.posix.sys.resource : getrlimit, rlimit, RLIMIT_FSIZE, setrlimit;
        import std.file : getAttributes, isSymlink, setAttributes, symlink;

        // a link stays a link, and the permissions the file's
        setAttributes(model, 384);   // rw-------
        auto link = buildPath(dir, "link.hcad");
        symlink("a.hcad", link);
        writeWhole(link, "three");
        assert(isSymlink(link) && readText(model) == "three" && (getAttributes(model) & 511) == 384);

        // no room for the whole: the old text stays, and no new file is left
        rlimit was;
        getrlimit(RLIMIT_FSIZE, &was);
        auto old = signal(SIGXFSZ, SIG_IGN);
        auto little = rlimit(1000, was.rlim_max);
        setrlimit(RLIMIT_FSIZE, &little);
        {
            scope (exit)
            {
                setrlimit(RLIMIT_FSIZE, &was);
                signal(SIGXFSZ, old);
            }
            assertThrown(writeWhole(model, new char[](100_000)));
        }
        assert(readText(model) == "three" && dirEntries(dir, SpanMode.shallow).array.length == 2);
    }
}
