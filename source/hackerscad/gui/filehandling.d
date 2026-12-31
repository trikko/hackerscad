/// The window's files: New, Open, Save and Save As, the models opened lately,
/// what is dropped on it, changes made on disk by others. Mixed into
/// MainWindow, as controlmethods.d is, only to keep app.d to a readable size.
module hackerscad.gui.filehandling;

mixin template FileHandling()
{
    void save() => saveThen(null);

    /// Saves (asking for a name when the file has none), then runs `then`. `named`: the file just
    /// chosen in the dialog, untitled.hcad too
    void saveThen(void delegate() then, string named = null)
    {
        import hackerscad.tool.files : writeWhole;
        if (named is null && fileless)
            return saveAs(then);
        try
        {
            // the window follows the new name once the file is there
            writeWhole(named !is null ? named : path, text());
            if (named !is null)
                pathIs(named);
            noFile = false;
            diskTime = mtimeOf(path);
            markSaved();
            note("saved " ~ path);
            remember(path);
        }
        catch (Exception e)
        {
            note("cannot save: " ~ e.msg);
            return;
        }
        if (then !is null)
            then();
    }

    /// The model is now in `file`, saved there: built again, since where its parts, features and sketches are
    /// in the code names the file, and imports go by its folder. (Code typed and not built: when it is built.)
    void pathIs(string file)
    {
        if (file == path)
            return;
        path = file;
        if (!codeStale)
            scheduleEvaluation(0);
    }

    void saveAs(void delegate() then = null)
    {
        auto d = new FileDialog;
        d.setInitialName(baseName(path));
        if (fileless)
        {
            import gid.gio.file : File;
            d.setInitialFolder(File.newForPath(saveFolder()));
        }
        d.save(window, null, (ObjectWrap src, AsyncResult res) {
            try
            {
                auto f = d.saveFinish(res);
                if (f is null)
                    return;
                if (f.getPath().length == 0)
                    return note("cannot save there: not a folder of this computer");
                saveThen(then, f.getPath());
            }
            catch (ErrorWrap)
            {
            }
        });
    }

    /// Whether the model has no file of its own yet: Save asks for one.
    bool fileless() => noFile || (baseName(path) == "untitled.hcad" && !exists(path));

    /// Where Save first offers to put a model of no file: its folder, unless that is inside the
    /// application's own (an example's, at the first start), or cannot be written; else Documents.
    string saveFolder()
    {
        import std.algorithm : startsWith;
        import std.file : thisExePath;
        import std.path : buildNormalizedPath, dirSeparator;
        immutable folder = buildNormalizedPath(dirName(path));
        immutable app = buildNormalizedPath(dirName(dirName(thisExePath)));
        bool writable(string d)
        {
            version (Posix)
            {
                import core.sys.posix.unistd : access, W_OK;
                import std.string : toStringz;
                return access(d.toStringz, W_OK) == 0;
            }
            else
                return true;
        }
        immutable inApp = folder == app || folder.startsWith(app ~ dirSeparator);
        if (!inApp && exists(folder) && writable(folder))
            return folder;
        import gid.glib.global : getUserSpecialDir;
        import gid.glib.types : UserDirectory;
        auto docs = getUserSpecialDir(UserDirectory.DirectoryDocuments);
        if (docs.length && exists(docs))
            return docs;
        import std.process : environment;
        return environment.get("HOME", environment.get("USERPROFILE", folder));
    }

    bool closeConfirmed;
    long diskTime;

    /// Runs `then` once unsaved changes are saved or knowingly discarded.
    /// Values set in the panel and not in the code are asked about first (`paramsDone`: already).
    void confirmDiscard(void delegate() then, bool paramsDone = false)
    {
        if (params.overrides.length && !paramsDone)
        {
            import gid.adw.alert_dialog : AlertDialog;
            import gid.adw.types : ResponseAppearance;
            import std.algorithm : sort;
            import std.array : array;
            auto names = params.overrides.keys.sort.map!(n => paramLabel(n)).array();
            auto d = new AlertDialog("Keep the parameters you changed?", format("%-(%s, %) %s set in the panel only. "
                ~ "Written into the code, %s stay%s with the model; if not, %s lost.", names,
                names.length > 1 ? "are" : "is", names.length > 1 ? "they" : "it", names.length > 1 ? "" : "s",
                names.length > 1 ? "they are" : "it is"));
            d.addResponse("cancel", "_Cancel");
            d.addResponse("discard", "_Discard");
            d.addResponse("write", "_Write to Code");
            d.setResponseAppearance("discard", ResponseAppearance.Destructive);
            d.setResponseAppearance("write", ResponseAppearance.Suggested);
            d.setDefaultResponse("write");
            d.setCloseResponse("cancel");
            d.connectResponse(null, (string response) {
                if (response == "write")
                    writeToCode(() => confirmDiscard(then, true));
                else if (response == "discard")
                    confirmDiscard(then, true);
            });
            d.present(window);
            return;
        }
        if (!modified)
            return then();
        import gid.adw.alert_dialog : AlertDialog;
        import gid.adw.types : ResponseAppearance;
        auto d = new AlertDialog(format("Save changes to “%s”?", baseName(path)),
            "If you don't save, your changes will be lost.");
        d.addResponse("cancel", "_Cancel");
        d.addResponse("discard", "_Discard");
        d.addResponse("save", "_Save");
        d.setResponseAppearance("discard", ResponseAppearance.Destructive);
        d.setResponseAppearance("save", ResponseAppearance.Suggested);
        d.setDefaultResponse("save");
        d.setCloseResponse("cancel");
        d.connectResponse(null, (string response) {
            if (response == "save")
                saveThen(then);
            else if (response == "discard")
                then();
        });
        d.present(window);
    }

    import hackerscad.gui.recovery : Recovery;
    Recovery recovery;   /// this window's changes not saved, kept aside

    /// Offers the changes a window that ended without saving them left (gui/recovery.d).
    void offerRecovery()
    {
        import gid.adw.alert_dialog : AlertDialog;
        import gid.adw.types : ResponseAppearance;
        import hackerscad.gui.recovery : abandoned;
        auto left = abandoned();
        if (left.code is null)
            return;
        auto d = new AlertDialog("Recover unsaved changes?", format("hackerscad closed before the changes to “%s” were "
            ~ "saved (%s). Recovered, they open here, not saved yet.", baseName(left.path), left.when));
        d.addResponse("later", "_Ask Later");
        d.addResponse("discard", "_Discard");
        d.addResponse("recover", "_Recover");
        d.setResponseAppearance("discard", ResponseAppearance.Destructive);
        d.setResponseAppearance("recover", ResponseAppearance.Suggested);
        d.setDefaultResponse("recover");
        d.setCloseResponse("later");
        d.connectResponse(null, (string response) {
            if (response == "discard")
                return left.forget();
            if (response != "recover")
                return left.leave();
            // what this window has by now is asked about first; given up on, they stay for the next one
            confirmDiscard(() {
                recover(left.path, left.noFile, left.code);
                // kept by this window from here on, before the old copy goes
                recovery.keep(true, revision, absolutePath(path), fileless, text());
                left.forget();
            });
        });
        d.present(window);
    }

    /// `code` as the changes not saved of the model in `file`.
    void recover(string file, bool neverSaved, string code)
    {
        agentText = null;
        path = file;
        noFile = neverSaved;
        params.overrides = null;
        params.preset = null;
        params.invalidate();
        firstResult = true;
        resetInterface();
        replaceCode(code);
        // against the file as it is now: Undo to that text is no change
        diskTime = neverSaved ? 0 : mtimeOf(path);
        hasSaved = false;
        if (diskTime)
            try
            {
                savedHash = codeHash(readText(path));
                hasSaved = true;
            }
            catch (Exception)
            {
            }
        modified = !hasSaved || codeHash(code) != savedHash;
        updateTitle();
        note("recovered the unsaved changes to " ~ baseName(path));
    }

    static long mtimeOf(string file)
    {
        import std.file : timeLastModified;
        try
            return exists(file) ? timeLastModified(file).stdTime : 0;
        catch (Exception)
            return 0;
    }

    bool diskPrompt;

    /// Reloads the file when it changed on disk: silently if there are no
    /// local changes, otherwise after asking.
    void checkDisk()
    {
        if (diskPrompt || !exists(path))
            return;
        immutable t = mtimeOf(path);
        if (t == diskTime || diskTime == 0)
            return;
        diskTime = t;
        string disk;
        try
            disk = readText(path);
        catch (Exception)
            return;
        if (disk == text())
            return;
        if (!modified)
        {
            reloadKeepingView(disk);
            note("reloaded " ~ baseName(path) ~ ": the file changed on disk");
            return;
        }
        import gid.adw.alert_dialog : AlertDialog;
        import gid.adw.types : ResponseAppearance;
        diskPrompt = true;
        auto d = new AlertDialog("The file changed on disk",
            format("“%s” was modified by another program, and you have unsaved changes here.", baseName(path)));
        d.addResponse("keep", "_Keep Mine");
        d.addResponse("reload", "_Reload");
        d.setResponseAppearance("reload", ResponseAppearance.Destructive);
        d.setCloseResponse("keep");
        immutable asked = path;
        d.connectResponse(null, (string response) {
            diskPrompt = false;
            // an agent can open another file meanwhile: this text is not its
            if (response == "reload" && path == asked)
                reloadKeepingView(disk);
        });
        d.present(window);
    }

    /// Replaces the text with the file's, keeping the cursor line and the parameters.
    void reloadKeepingView(string disk)
    {
        TextIter it;
        buffer.getIterAtMark(it, buffer.getInsert());
        immutable line = it.getLine();
        // the file as it is on disk: built, whether or not the window rebuilds as one types
        programEdit = true;
        scope (exit)
            programEdit = false;
        buffer.setText(disk);
        TextIter at;
        if (buffer.getIterAtLine(at, line))
            placeCursorQuietly(at);
        markSaved();
    }

    void newFile() => confirmDiscard(&startNew);

    /// A new model from the template (New, Ctrl+N, the control socket).
    void startNew()
    {
        path = buildPath(dirName(path), "untitled.hcad");
        noFile = false;
        params.overrides = null;
        params.preset = null;
        params.invalidate();
        firstResult = true;
        resetInterface();
        replaceCode(newModelTemplate);
        diskTime = 0;
        markSaved();
    }

    void openFile() => confirmDiscard(&chooseFile);

    void chooseFile()
    {
        import gid.gtk.file_filter : FileFilter;
        import gid.gio.list_store : ListStore;

        auto d = new FileDialog;
        d.setTitle("Open a hackerscad model");
        auto filters = new ListStore(FileFilter._getGType());
        auto models = new FileFilter;
        models.setName("hackerscad models (*.hcad)");
        models.addSuffix("hcad");
        filters.append(models);
        auto meshes = new FileFilter;
        meshes.setName("Meshes, CAD files and drawings, to use with load() in a model (*.stl, *.obj, *.ply, *.3mf, *.glb, *.gltf, *.step, *.svg, *.dxf)");
        foreach (ext; importable)
            meshes.addSuffix(ext[1 .. $]);
        filters.append(meshes);
        auto all = new FileFilter;
        all.setName("All files");
        all.addPattern("*");
        filters.append(all);
        d.setFilters(filters);
        d.setDefaultFilter(models);
        d.open(window, null, (ObjectWrap src, AsyncResult res) {
            try
            {
                auto f = d.openFinish(res);
                if (f !is null)
                    openModel(f.getPath());
            }
            catch (ErrorWrap)
            {
            }
        });
    }

    /// Files a model can use with load(), not open as a model.
    static immutable importable = [".stl", ".obj", ".ply", ".3mf", ".glb", ".gltf", ".step", ".stp", ".svg", ".dxf"];

    /// Why `file` is not a model hackerscad can open (null if it is one).
    static string notAModel(string file)
    {
        import std.uni : toLower;

        immutable ext = extension(file).toLower;
        // two short paragraphs: the dialog centres its text, and one long block reads badly
        if (importable.canFind(ext))
        {
            immutable kind = ext[1 .. $].toUpper;
            return format("“%s” is %s %s file: hackerscad opens models written as code (.hcad files).\n\n"
                ~ "A model can use it with load(\"%s\").", baseName(file), "AEFHILMNORSX".canFind(kind[0]) ? "an" : "a",
                kind, baseName(file));
        }
        if (ext != ".hcad")
            return format("hackerscad opens models written as code (.hcad files), and “%s” is not one.%s",
                baseName(file), ext.length ? format("\n\n%s files are not supported.", ext) : "");
        // a .hcad that is not text (a binary renamed, a broken download, an old encoding)
        import hackerscad.tool.files : notText;
        return notText(file);
    }

    /// Opens `file` if it is a model, else says why not (and for a mesh or
    /// CAD file, offers a new model that loads it).
    void openModel(string file)
    {
        if (auto why = notAModel(file))
            return refuseFile(file, why);
        load(file);
    }

    void refuseFile(string file, string why)
    {
        import gid.adw.alert_dialog : AlertDialog;
        import gid.adw.types : ResponseAppearance;
        import std.uni : toLower;

        immutable canLoad = importable.canFind(extension(file).toLower);
        auto d = new AlertDialog("Not a hackerscad model", why);
        if (canLoad)
        {
            d.addResponse("cancel", "_Cancel");
            d.addResponse("new", "_New model that loads it");
            d.setResponseAppearance("new", ResponseAppearance.Suggested);
            d.setDefaultResponse("new");
            d.setCloseResponse("cancel");
            d.connectResponse(null, (string response) {
                if (response == "new")
                    confirmDiscard(() => newModelLoading(file));
            });
        }
        else
        {
            d.addResponse("ok", "_OK");
            d.setCloseResponse("ok");
        }
        d.present(window);
    }

    /// A file dropped on the window: a model opened, or a mesh or CAD file loaded by a new model, once the
    /// user says so (and has saved or given up the changes not saved); anything else, why not.
    void askOpenDropped(string file, size_t count)
    {
        import gid.adw.alert_dialog : AlertDialog;
        import gid.adw.types : ResponseAppearance;
        import std.uni : toLower;

        immutable ext = extension(file).toLower;
        immutable model = ext == ".hcad";
        if (auto why = notAModel(file))
            if (!importable.canFind(ext))
                return refuseFile(file, why);
        string text = model
            ? format("It opens in this window, in place of “%s”.", baseName(path))
            : format("hackerscad opens models written as code: a new model can load “%s” with load(), to cut it, "
                ~ "add to it or measure it.", baseName(file));
        if (count > 1)
            text ~= format("\n\nOnly the first of the %d files dropped.", count);
        if (modified)
            text ~= format("\n\n“%s” has changes not saved.", baseName(path));
        auto d = new AlertDialog(model ? format("Open “%s”?", baseName(file))
            : format("A new model that loads “%s”?", baseName(file)), text);
        void act()
        {
            if (model)
                load(file);
            else
                newModelLoading(file);
        }
        d.addResponse("cancel", "_Cancel");
        if (modified)
        {
            d.addResponse("discard", model ? "_Discard changes and open" : "_Discard changes");
            d.addResponse("save", model ? "_Save and open" : "_Save first");
            d.setResponseAppearance("discard", ResponseAppearance.Destructive);
            d.setResponseAppearance("save", ResponseAppearance.Suggested);
            d.setDefaultResponse("save");
        }
        else
        {
            d.addResponse("open", model ? "_Open" : "_New model");
            d.setResponseAppearance("open", ResponseAppearance.Suggested);
            d.setDefaultResponse("open");
        }
        d.setCloseResponse("cancel");
        d.connectResponse(null, (string response) {
            if (response == "open" || response == "discard")
                act();
            else if (response == "save")
                saveThen(() => act());
        });
        d.present(window);
    }

    /// A new, unsaved model next to `file` that loads it as a part.
    void newModelLoading(string file)
    {
        import std.uni : isAlphaNum;
        import std.path : stripExtension;

        auto stem = baseName(stripExtension(file));
        string name;
        foreach (dchar c; stem)
            name ~= c.isAlphaNum && c < 128 ? c : '_';
        if (name.length == 0 || (name[0] >= '0' && name[0] <= '9'))
            name = "model_" ~ name;
        auto target = buildPath(dirName(file), name ~ ".hcad");
        for (int k = 2; exists(target); k++)
            target = buildPath(dirName(file), format("%s_%d.hcad", name, k));
        agentText = null;
        path = target;
        noFile = false;
        params.overrides = null;
        params.preset = null;
        params.invalidate();
        firstResult = true;
        resetInterface();
        import std.uni : toLower;
        immutable drawing = [".svg", ".dxf"].canFind(extension(file).toLower);
        replaceCode(drawing
            ? format("module %s;\n\nimport std;\n\n"
                ~ "// the outlines of %s, from the same folder as this model, made a plate\n"
                ~ "@part\nSolid imported() => load(\"%s\")\n    .extrude(3.mm);\n", name, baseName(file), baseName(file))
            : format("module %s;\n\nimport std;\n\n"
                ~ "// %s, from the same folder as this model: cut it, add to it, measure it\n"
                ~ "@part\nSolid imported() => load(\"%s\");\n", name, baseName(file), baseName(file)));
        diskTime = 0;
        modified = true;
        hasSaved = false;
        updateTitle();
    }

    void load(string file)
    {
        // read before anything changes: a file that cannot be read left the window on its path with the text of
        // the model before, and Save wrote that over it
        auto code = readText(file);
        agentText = null;
        path = file;
        noFile = false;
        params.overrides = null;
        params.preset = null;
        params.invalidate();
        firstResult = true;
        resetInterface();
        replaceCode(code);
        diskTime = mtimeOf(path);
        markSaved();
        remember(path);
    }

    // ---- the models opened lately

    gid.gio.menu.Menu recentMenu;   /// Open Recent: filled from the system's list, again when it changes

    /// `file` among the documents used lately, in the list GTK keeps for the desktop (recently-used.xbel):
    /// docks and launchers show it by the program's icon, and Open Recent here.
    static void remember(string file)
    {
        import gid.gtk.recent_manager : RecentManager;
        import std.path : absolutePath;
        try
            RecentManager.getDefault().addItem(File.newForPath(absolutePath(file)).getUri());
        catch (Exception)
        {
        }
    }

    /// The models used lately, the newest first: .hcad files of the system's list that are still there
    /// (opened or saved here, or chosen in the file dialog).
    static string[] recentModels(size_t most = 10)
    {
        import gid.gtk.recent_manager : RecentManager;
        import std.algorithm : sort;
        import std.typecons : Tuple;
        Tuple!(long, string)[] found;
        foreach (info; RecentManager.getDefault().getItems())
        {
            if (!info.isLocal() || !info.getUri().endsWith(".hcad"))
                continue;
            immutable file = File.newForUri(info.getUri()).getPath();
            if (file.length == 0 || !exists(file))
                continue;
            auto when = info.getModified();
            found ~= Tuple!(long, string)(when is null ? 0 : when.toUnix(), file);
        }
        found.sort!((a, b) => a[0] > b[0]);
        string[] r;
        foreach (f; found)
            if (r.length < most)
                r ~= f[1];
        return r;
    }

    /// Open Recent's entries: the models, each with its folder (home as ~), and Clear.
    void fillRecent()
    {
        import gid.gio.menu_item : MenuItem;
        import gid.glib.variant : Variant;
        import std.path : expandTilde;
        static import std.algorithm;
        if (recentMenu is null)
            return;
        recentMenu.removeAll();
        auto models = recentModels();
        auto files = new gid.gio.menu.Menu;
        immutable home = expandTilde("~");
        foreach (f; models)
        {
            auto dir = dirName(f);
            if (std.algorithm.startsWith(dir, home))
                dir = "~" ~ dir[home.length .. $];
            auto item = new MenuItem(baseName(f) ~ "  —  " ~ dir, null);
            item.setActionAndTargetValue("win.open-recent", Variant.newString(f));
            files.appendItem(item);
        }
        recentMenu.appendSection(null, files);
        auto clear = new gid.gio.menu.Menu;
        clear.append(models.length ? "Clear the List" : "No Models Opened Yet", models.length ? "win.clear-recent" : "win.none");
        recentMenu.appendSection(null, clear);
    }

    /// Takes the models out of the list of recent documents (other files stay).
    void clearRecent()
    {
        import gid.gtk.recent_manager : RecentManager;
        auto m = RecentManager.getDefault();
        foreach (info; m.getItems())
            if (info.getUri().endsWith(".hcad"))
                try
                    m.removeItem(info.getUri());
                catch (Exception)
                {
                }
        fillRecent();
    }

    /// Opens `file`, chosen in Open Recent, asking first about unsaved changes.
    void openRecent(string file)
    {
        if (!exists(file))
        {
            info(file ~ " is no longer there");
            fillRecent();
            return;
        }
        confirmDiscard(() => load(file));
    }
}
