"""Builds the synthetic state.vscdb fixtures (VS Code's ItemTable layout) for context/sqlite.rs and
context/model.rs. Run with python3 from this directory; the output is committed. Every value is made up."""

import json
import os
import shutil
import sqlite3

KEY = "src.vs.platform.reactivestorage.browser.reactiveStorageServiceImpl.persistentStorage.applicationUser"


def app_user(model):
    # Big enough to spill onto overflow pages, like the real value.
    return json.dumps(
        {
            "useOpenAIKey": False,
            "aiSettings": {
                "composerModel": model,
                "cmdKModel": "cmdk-model",
                "modelConfig": {
                    "composer": {"modelName": model, "maxMode": False},
                    "cmd-k": {"modelName": "cmdk-model"},
                },
                "userAddedModels": [f"model-{i}" for i in range(400)],
            },
        }
    )


def fill(con):
    con.execute("CREATE TABLE IF NOT EXISTS ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)")
    con.execute("CREATE TABLE IF NOT EXISTS cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)")
    for i in range(300):
        con.execute("INSERT INTO ItemTable VALUES (?, ?)", (f"workbench.filler.{i:04d}", "x" * 180))
        con.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", (f"bubbleId:{i}", "a chat bubble nobody reads"))
    con.execute("INSERT INTO ItemTable VALUES (?, ?)", ("cursorAuth/accessToken", "not-a-real-token"))
    recent = {"entries": [{"folderUri": "file:///Users/someone/code/recent%20app"}, {"fileUri": "file:///tmp/a.txt"}]}
    con.execute("INSERT INTO ItemTable VALUES (?, ?)", ("history.recentlyOpenedPathsList", json.dumps(recent, separators=(",", ":"))))


def fresh(name):
    for suffix in ("", "-wal", "-shm", "-journal"):
        if os.path.exists(name + suffix):
            os.remove(name + suffix)


fresh("plain.vscdb")
con = sqlite3.connect("plain.vscdb")
con.execute("PRAGMA page_size = 4096")
fill(con)
con.execute("INSERT INTO ItemTable VALUES (?, ?)", (KEY, app_user("claude-sonnet-5-5")))
con.commit()
con.close()

fresh("work.vscdb")
con = sqlite3.connect("work.vscdb")
con.execute("PRAGMA page_size = 4096")
con.execute("PRAGMA journal_mode = WAL")
con.execute("PRAGMA wal_autocheckpoint = 0")
fill(con)
con.execute("INSERT INTO ItemTable VALUES (?, ?)", (KEY, app_user("claude-sonnet-5-5")))
con.commit()
con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
# The newer choice lives only in the WAL, as it does while the editor runs.
con.execute("INSERT INTO ItemTable VALUES (?, ?)", (KEY, app_user("grok-4.7")))
con.commit()
fresh("wal.vscdb")
shutil.copy("work.vscdb", "wal.vscdb")
shutil.copy("work.vscdb-wal", "wal.vscdb-wal")
con.close()
fresh("work.vscdb")
