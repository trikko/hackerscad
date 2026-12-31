/// Models' files read and written with care: a save that fails halfway
/// leaves the file as it was, and what is not text is refused with the reason.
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

/// Why `file` cannot be read as a model's code: it is not text, or not in
/// UTF-8 (null when it can).
string notText(string file)
{
    import std.algorithm : canFind;
    import std.file : read;
    import std.format : format;
    import std.path : baseName;
    import std.utf : UTFException, validate;
    const(char)[] all;
    try
        all = cast(const(char)[]) read(file);
    catch (Exception e)
        return format("“%s” cannot be read: %s", baseName(file), e.msg);
    if (all[0 .. all.length < 4096 ? $ : 4096].canFind('\0'))
        return format("“%s” is not a text file: a hackerscad model is code.", baseName(file));
    try
        validate(all);
    catch (UTFException)
        return format("“%s” is not in UTF-8, the encoding of a hackerscad model: open it in a text editor and save it "
            ~ "as UTF-8.", baseName(file));
    return null;
}

/// `s` as it is when it is valid UTF-8, else with � for what is not. A model
/// can cut a letter in two ("è"[0]), and JSON with half a letter is refused
/// whole by who reads it.
string validText(string s)
{
    import std.utf : decode, UTFException, validate;
    try
    {
        validate(s);
        return s;
    }
    catch (UTFException)
    {
    }
    import std.array : appender;
    auto r = appender!string;
    for (size_t i; i < s.length;)
    {
        immutable from = i;
        try
        {
            decode(s, i);
            r ~= s[from .. i];
        }
        catch (UTFException)
        {
            // that byte alone: what follows may be good
            r ~= '\uFFFD';
            i = from + 1;
        }
    }
    return r[];
}

unittest
{
    assert(validText("perché") is "perché" || validText("perché") == "perché");
    assert(validText("x" ~ "è"[0 .. 1] ~ "y") == "x\uFFFDy");
}

unittest
{
    import std.algorithm : canFind;
    import std.array : array;
    import std.conv : text;
    import std.exception : assertThrown;
    import std.file : dirEntries, exists, mkdirRecurse, readText, rmdirRecurse, SpanMode, tempDir, write;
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

    assert(notText(model) is null);
    write(model, cast(const(void)[]) "// caff\xE8\n");
    assert(notText(model).canFind("UTF-8"));
    write(model, "a\0b");
    assert(notText(model).canFind("not a text file"));
    assert(notText(buildPath(dir, "none.hcad")).canFind("cannot be read"));
}
