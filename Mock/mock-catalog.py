"""
mock-catalog.py — a zero-dependency fake groove-catalog server for previewing
the Groove iOS app without a real backend.

Serves canned tracks, plays, releases, enrich jobs, pending associations, status,
and generated cover art on http://127.0.0.1:7073 — everything the app reads.

Run:   python3 Mock/mock-catalog.py
Then:  launch the app in a simulator and connect to host 127.0.0.1, port 7073.

Pure Python 3 standard library. Leave it running in a terminal; Ctrl-C to stop.

MOCK_EDITION_QUESTION=1 opens a "which pressing is playing?" question on
/status, offering two of the library's releases (rel-0 and rel-3); choosing or
dismissing closes it.

MOCK_TRACK_CHANGING=1 puts track_changing on /status: the equipment was told to
go to another track, and what plays now has no name yet.

MOCK_EDITION_NOTICE=1 puts an edition_notice on /status: the board chose the
vinyl of those two by itself. Choosing the other or keeping it takes the
notice away.

PUT /identity/album-programme/next-record ("Play Next") arms the release as the
next record and /status carries next_record until DELETE; with a record
playing (no IDLE=1) it answers 409, as groove-identity does.

The stylus inventory (/catalog/styli) starts with one stylus mounted, two
stored (one never used, so it can be deleted), one retired and one stretch of
vinyl heard with no stylus on; every write changes it until the mock restarts,
and answers with an undo that POST /catalog/styli/undo takes back.

RIG_URL=http://127.0.0.1:7099 sends /rig/* (but /rig/capture/*) to a groove-rig
running there instead of the canned rig answers, as groove-catalog does: a
local groove-rig with a fake DeviceLink bridge shows the DeviceLink screens.

Scenarios, for checking a screen against what a board does:
  FAIL_PREFIX=/rig/,/enrich/providers/   every write (POST/PUT/PATCH/DELETE) whose
      path starts with one of these answers 502 {"error": "..."}: the apps'
      failed-action messages, with their Retry.
  IDLE=1          nothing is playing and no album waits to be added: the
      Library grid starts with a release card.
  ASSOC_AFTER=20  the pending associations appear only this many seconds after
      start: a banner that arrives after the grid loaded.
  WARM_UP=30      the amplifier reads warming_up, with warming_up_until this
      many seconds after start, as groove-rig does after a power_on it sent:
      the remote's warm-up countdown. Past it, /rig/status reads on.
  SETUP=new       a board just set up: no enricher is on (/status has no
      enricher_chain) and no recognition provider has credentials, as
      groove-catalog and groove-identity answer before anything is configured.
      Home's "Finish Setting Up" card asks for both.
  SETUP=enriched  the enrichers are done, the recognition provider is not: the
      card offers only the optional step, with Not Now.
  OLDER_BOARD=1   a board one release behind the app (v1.0.2): the recognition
      providers answer has no follow_track_changes, so the Providers screen
      shows no Follow Skipped Tracks switch.
  UPDATES=unset   board updates (/system/updates, groove-updater's status as
      groove-catalog forwards it): nobody answered "automatic or ask first"
      yet, so the apps ask. Other values: available (ask first, a release with
      a security fix waits for approval), plain_notes (the same without the
      security fix, its notes written before the release notes format), installed (automatic, a release just
      installed), rolled_back (the last install was rolled back), off (the
      updater is off: 503). Unset: ask first and
      up to date. The preference, approval, reminder and check change the
      mock's state; ask_user turns false once the release is put off.
      time_zone is "" until a phone sends one (PUT .../time_zone; 400 for "").
                  GET /system/logs answers a small gzip support log, 503 as above.
                  Backup (groove-system docs/backup.md): GET /system/backup
                  answers last_backup_at (null until a download), GET
                  /system/backup/download a small archive and sets it, POST
                  /system/restore takes any body and answers 202 with the
                  status; /system/updates then reads phase "restoring" for
                  8 s, then last_restore "restored"; 503 as above.
                  GET/PUT /system/name is the board's name; "Oceano Taken"
                  answers 409, as a name another board has.
  MOCK_LOG=1      prints each request, with the seconds since start.
"""

import time
START = time.time()
import copy, json, os, struct, zlib, http.server, socketserver, re
from urllib.parse import urlparse, parse_qs

# The name the owner gave the board; "" for its default one.
BOARD_NAME = ""
EDITION_QUESTION_OPEN = os.environ.get("MOCK_EDITION_QUESTION") == "1"
EDITION_NOTICE_STANDS = os.environ.get("MOCK_EDITION_NOTICE") == "1"
# A skip on the equipment left the track in playback, and the next has no name yet.
TRACK_CHANGING = os.environ.get("MOCK_TRACK_CHANGING") == "1"
# The record the owner said goes on next (groove-identity next_record), or None.
NEXT_RECORD = None
RIG_URL = os.environ.get("RIG_URL", "").rstrip("/")
WARM_UP = float(os.environ.get("WARM_UP", "0"))
SETUP = os.environ.get("SETUP", "")
OLDER_BOARD = os.environ.get("OLDER_BOARD") == "1"

def png(r,g,b):
    w=h=160
    raw=bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            # subtle diagonal shade
            f=0.7+0.3*((x+y)/(w+h))
            raw+=bytes([int(r*f),int(g*f),int(b*f)])
    def chunk(t,d): 
        c=t+d; return struct.pack(">I",len(d))+c+struct.pack(">I",zlib.crc32(c)&0xffffffff)
    sig=b'\x89PNG\r\n\x1a\n'
    ihdr=struct.pack(">IIBBBBB",w,h,8,2,0,0,0)
    idat=zlib.compress(bytes(raw),9)
    return sig+chunk(b'IHDR',ihdr)+chunk(b'IDAT',idat)+chunk(b'IEND',b'')

COVERS=[png(79,209,217),png(197,160,89),png(107,201,168),png(224,112,112),png(120,110,180),png(90,140,200)]

ARTISTS=[("Midnight Oil","Diesel and Dust","The Dead Heart","acrcloud"),
 ("Peter Gabriel","So","Sledgehammer","audd"),
 ("The Cure","Mixed Up","Lullaby","local_index"),
 ("Fleetwood Mac","Rumours","The Chain","acrcloud"),
 ("Talking Heads","Remain in Light","Once in a Lifetime","audd"),
 ("Kate Bush","Hounds of Love","Running Up That Hill","acrcloud"),
 ("Gary Moore","Still Got the Blues","Walking by Myself","local_index"),
 ("Dire Straits","Brothers in Arms","So Far Away","acrcloud")]

def track(i):
    a=ARTISTS[i%len(ARTISTS)]
    return {"id":100+i,"artist":a[0],"title":a[2],"album":a[1],
        "provider_artist":a[0],"provider_title":a[2],"provider_album":a[1],
        "has_display_override": i%4==0,"isrc":"GBAAA00000%02d"%i,
        "release_format":["vinyl","cd","digital"][i%3],
        "confirmed_release_format":["vinyl","cd","digital"][i%3],
        "release_confirmed": i%3==0,"duration_ms":180000+i*7000}

def play(i):
    a=ARTISTS[i%len(ARTISTS)]
    ident = i%5!=4
    return {"id":900+i,"listener_epoch":5000+i,"track_id":(100+i) if ident else None,
        "started_at":"2026-07-12T18:%02d:00Z"%(59-i if i<59 else 0),
        "source":a[3] if ident else "","reason":"" if ident else "no_match",
        "artist":a[0] if ident else "","title":a[2] if ident else "","album":a[1] if ident else "",
        "artwork_url":"/catalog/artwork/tracks/%d"%(100+i),
        "release_confirmed": i%3==0,"release_format":["vinyl","cd","digital"][i%3],
        "confidence":0.9-(i%5)*0.05,"duration_ms":180000+i*5000}

def release(i):
    a=ARTISTS[i%len(ARTISTS)]
    return {"source":["user","musicbrainz","discogs"][i%3],"release_id":"rel-%d"%i,
        "artist":a[0],"album":a[1],"year":str(1980+i),"release_format":["vinyl","cd","digital"][i%3],
        "label":"Columbia","country":"US","artwork_url":"/catalog/artwork/tracks/%d"%(100+i),
        "owned": i%3==0,"deletable": i%3==0,"tracklist_count":10+i,"catalog_tracks":i%4,
        "confirmed_at":"2026-07-10T12:00:00Z"}

def edition_candidates():
    """The two releases the record playing could be: the vinyl, then the CD."""
    a, b = release(0), release(3)
    return {"artist": a["artist"], "album": a["album"], "track_id": 100, "candidates": [
        {"source": a["source"], "release_id": a["release_id"], "album": a["album"], "year": "1977",
         "release_format": "vinyl", "artwork_url": a["artwork_url"], "tracklist_count": 10, "position": "A1"},
        {"source": b["source"], "release_id": b["release_id"], "album": b["album"], "year": "2001",
         "release_format": "cd", "artwork_url": b["artwork_url"], "tracklist_count": 12, "position": "1"},
    ]}

def edition_question():
    q = edition_candidates()
    q["candidates"][0].update({"suggested": True, "suggested_why": "the detector hears vinyl"})
    return q

def edition_notice():
    n = edition_candidates()
    chosen = n["candidates"][0]
    n.update({"chosen_at": "2026-12-05T13:00:00Z", "source": chosen["source"], "release_id": chosen["release_id"],
        "why": "the detector hears vinyl, which rules out every other release"})
    return n

# The stylus inventory (groove-catalog docs/stylus-policy.md): the owner's mount
# periods decide which stylus wore what; vinyl heard with none on is a gap. Here
# each period and gap carries its hours, and the writes move them around.
STYLI = [
    {"id":3,"catalog_id":9,"brand":"Ortofon","model":"2M Blue","stylus_profile":"Nude Elliptical",
     "lifetime_hours":800,"initial_used_hours":0,"installed_at":"2026-05-01T10:00:00Z","is_custom":False,
     "retired_at":None,"mounts":[
        {"id":4,"mounted_at":"2026-11-20T09:00:00Z","unmounted_at":None,"vinyl_hours":92.4},
        {"id":3,"mounted_at":"2026-05-01T10:00:00Z","unmounted_at":"2026-11-10T18:00:00Z","vinyl_hours":220}]},
    {"id":4,"catalog_id":9,"brand":"Ortofon","model":"2M Blue","stylus_profile":"Nude Elliptical",
     "lifetime_hours":800,"initial_used_hours":0,"installed_at":"2026-12-01T10:00:00Z","is_custom":False,
     "retired_at":None,"mounts":[]},
    {"id":2,"catalog_id":2,"brand":"Denon","model":"DL-103","stylus_profile":"Conical",
     "lifetime_hours":500,"initial_used_hours":12,"installed_at":"2026-03-01T10:00:00Z","is_custom":False,
     "retired_at":None,"mounts":[
        {"id":2,"mounted_at":"2026-03-01T10:00:00Z","unmounted_at":"2026-05-01T10:00:00Z","vinyl_hours":41.5}]},
    {"id":1,"catalog_id":6,"brand":"Audio-Technica","model":"AT-VM95ML","stylus_profile":"MicroLine",
     "lifetime_hours":1000,"initial_used_hours":0,"installed_at":"2025-06-01T10:00:00Z","is_custom":False,
     "retired_at":"2026-03-01T10:00:00Z","mounts":[
        {"id":1,"mounted_at":"2025-06-01T10:00:00Z","unmounted_at":"2026-03-01T10:00:00Z","vinyl_hours":1012}]},
]
STYLUS_GAPS = [{"from":"2026-11-10T18:00:00Z","to":"2026-11-20T09:00:00Z","vinyl_hours":2.5}]
STYLUS_IDS = {"stylus":4,"mount":4}
LIFECYCLE_ORDER = {"mounted":0,"stored":1,"retired":2}

def next_stylus_id(kind):
    STYLUS_IDS[kind] += 1; return STYLUS_IDS[kind]

def stylus_lifecycle(s):
    if any(m["unmounted_at"] is None for m in s["mounts"]): return "mounted"
    return "retired" if s["retired_at"] else "stored"

def stylus_metrics(s):
    vinyl = sum(m["vinyl_hours"] for m in s["mounts"])
    total = s["initial_used_hours"] + vinyl
    wear = min(total * 100 / s["lifetime_hours"], 999) if s["lifetime_hours"] else 0
    state = "overdue" if wear > 100 else "soon" if wear >= 90 else "plan" if wear >= 70 else "healthy"
    return {"vinyl_hours_since_install":round(vinyl,2),"stylus_hours_total":round(total,2),
        "remaining_hours":round(max(s["lifetime_hours"] - total, 0),2),"wear_percent":round(wear,2),"state":state}

def stylus_entry(s):
    profile = {k: v for k, v in s.items() if k not in ("mounts", "retired_at")}
    profile["state"] = stylus_lifecycle(s)
    if s["retired_at"]: profile["retired_at"] = s["retired_at"]
    mounts = [{k: v for k, v in m.items() if v is not None} for m in sorted(s["mounts"], key=lambda m: m["mounted_at"], reverse=True)]
    return {"profile":profile,"metrics":stylus_metrics(s),"mounts":mounts}

def stylus_inventory():
    styli = sorted(STYLI, key=lambda s: (LIFECYCLE_ORDER[stylus_lifecycle(s)], -s["id"]))
    return {"styli":[stylus_entry(s) for s in styli],
        "unattributed":{"vinyl_hours":round(sum(g["vinyl_hours"] for g in STYLUS_GAPS),2),
            "gaps":[{k: v for k, v in g.items() if v is not None} for g in STYLUS_GAPS]}}

def mounted_stylus():
    return next((s for s in STYLI if stylus_lifecycle(s) == "mounted"), None)

def stylus_state():
    s = mounted_stylus()
    if not s:
        return {"active":False,"metrics":{"vinyl_hours_since_install":0,"stylus_hours_total":0,
            "remaining_hours":0,"wear_percent":0,"state":"healthy"}}
    e = stylus_entry(s)
    return {"active":True,"profile":e["profile"],"metrics":e["metrics"]}

def stylus_model(s, body):
    """A StylusRequest's model fields onto a stylus: a catalog_id, or brand/model/profile/lifetime."""
    item = next((i for i in stylus_catalog()["items"] if i["id"] == body.get("catalog_id")), None)
    if item:
        s.update(catalog_id=item["id"], brand=item["brand"], model=item["model"],
            stylus_profile=item["stylus_profile"], lifetime_hours=item["recommended_hours"], is_custom=False)
    elif body.get("brand") or body.get("model"):
        s.update(catalog_id=None, brand=body.get("brand",""), model=body.get("model",""),
            stylus_profile=body.get("stylus_profile",""), lifetime_hours=int(body.get("lifetime_hours") or 0), is_custom=True)
    if not s.get("brand"): return "a catalog_id, or brand and model, is required"
    s["initial_used_hours"] = 0 if body.get("is_new", True) else float(body.get("initial_used_hours") or 0)
    return None

def stylus_new(body, like=None):
    s = dict(like or {}, id=next_stylus_id("stylus"), installed_at=now_utc(), retired_at=None, mounts=[])
    err = stylus_model(s, body)
    return (None, err) if err else (s, None)

def stylus_take_gap(frm, to):
    """The hours of the gap a period now covers, taken out of the unattributed vinyl."""
    gap = next((g for g in STYLUS_GAPS if g["from"] == frm and g.get("to") == to), None)
    if not gap: return 0
    STYLUS_GAPS.remove(gap); return gap["vinyl_hours"]

def stylus_mount(s, at):
    if s["retired_at"]: return "a retired stylus can't be mounted: restore it first"
    if stylus_lifecycle(s) == "mounted": return "stylus is already mounted"
    current = mounted_stylus()
    if current: stylus_unmount(current, at)
    s["mounts"].append({"id":next_stylus_id("mount"),"mounted_at":at,"unmounted_at":None,"vinyl_hours":stylus_take_gap(at, None)})
    return None

def stylus_unmount(s, at):
    open_ = next((m for m in s["mounts"] if m["unmounted_at"] is None), None)
    if not open_: return "stylus is not mounted"
    open_["unmounted_at"] = at
    return None

# Undo, as groove-catalog's: every inventory write answers with an undo (opaque
# to the apps), and POST /catalog/styli/undo with it unchanged takes the write
# back, unless the styli changed since.
STYLUS_UNDO = {"version": 0, "snapshots": {}}

def stylus_snapshot():
    return copy.deepcopy((STYLI, STYLUS_GAPS, STYLUS_IDS))

def stylus_undo(body):
    snapshot = STYLUS_UNDO["snapshots"].get((body.get("before") or {}).get("snapshot"))
    if snapshot is None or body.get("after") != str(STYLUS_UNDO["version"]):
        return 400, {"error": "The styli changed since that change; nothing was undone."}
    styli, gaps, ids = copy.deepcopy(snapshot)
    STYLI[:] = styli; STYLUS_GAPS[:] = gaps; STYLUS_IDS.update(ids)
    STYLUS_UNDO["version"] += 1
    return 200, stylus_inventory()

def stylus_route(method, path, body):
    """(status code, answer) for a stylus request, with the undo of an inventory write; None for any other path."""
    if path == "/catalog/styli/undo" and method == "POST": return stylus_undo(body)
    before = stylus_snapshot()
    routed = stylus_route_raw(method, path, body)
    if routed and routed[0] == 200 and method != "GET":
        STYLUS_UNDO["version"] += 1
        version = STYLUS_UNDO["version"]
        # A delete and a model edit have no undo, like the catalog's answers.
        whole_stylus = re.fullmatch(r"/catalog/styli/\d+", path) and method in ("PUT", "DELETE")
        if path.startswith("/catalog/styli") and not whole_stylus:
            STYLUS_UNDO["snapshots"][version] = before
            routed = (200, dict(routed[1], undo={"before": {"snapshot": version}, "after": str(version)}))
    return routed

def stylus_route_raw(method, path, body):
    """(status code, answer) for a /catalog/stylus* or /catalog/styli* request; None for any other path."""
    if path == "/catalog/stylus/catalog" and method == "GET": return 200, stylus_catalog()
    if path == "/catalog/stylus":
        if method == "GET": return 200, stylus_state()
        if method == "PUT":
            s = mounted_stylus()
            if s:
                err = stylus_model(s, body)
            else:
                s, err = stylus_new(body)
                if s: STYLI.append(s); stylus_mount(s, now_utc())
            return (400, {"error": err}) if err else (200, stylus_state())
    if path == "/catalog/stylus/replace" and method == "POST":
        old = mounted_stylus()
        if not old: return 400, {"error": "no stylus mounted"}
        s, err = stylus_new(body, like={k: v for k, v in old.items() if k not in ("id", "mounts")})
        if err: return 400, {"error": err}
        now = now_utc(); stylus_unmount(old, now); old["retired_at"] = now
        STYLI.append(s); stylus_mount(s, now)
        return 200, stylus_state()
    if path == "/catalog/styli":
        if method == "GET": return 200, stylus_inventory()
        if method == "POST":
            s, err = stylus_new(body)
            if err: return 400, {"error": err}
            STYLI.append(s)
            if body.get("mount"): stylus_mount(s, body.get("at") or now_utc())
            return 200, stylus_inventory()
    m = re.match(r"/catalog/styli/(\d+)(?:/(mount|unmount|retire|unretire|mounts)(?:/(\d+))?)?$", path)
    if not m: return None
    s = next((x for x in STYLI if x["id"] == int(m.group(1))), None)
    if not s: return 404, {"error": "stylus not found"}
    action, at = m.group(2), body.get("at") or now_utc()
    err = None
    if action is None and method == "PUT": err = stylus_model(s, body)
    elif action is None and method == "DELETE":
        if stylus_metrics(s)["vinyl_hours_since_install"] > 0: err = "stylus has vinyl hours: retire it instead"
        else: STYLI.remove(s)
    elif action == "mount": err = stylus_mount(s, at)
    elif action == "unmount": err = stylus_unmount(s, at)
    elif action == "retire":
        if stylus_lifecycle(s) == "mounted": stylus_unmount(s, at)
        s["retired_at"] = at
    elif action == "unretire": s["retired_at"] = None
    elif action == "mounts" and m.group(3) is None and method == "POST":
        if not body.get("mounted_at") or not body.get("unmounted_at"): err = "mounted_at and unmounted_at are required"
        else: s["mounts"].append({"id":next_stylus_id("mount"),"mounted_at":body["mounted_at"],
            "unmounted_at":body["unmounted_at"],"vinyl_hours":stylus_take_gap(body["mounted_at"], body["unmounted_at"])})
    elif action == "mounts" and m.group(3):
        period = next((p for p in s["mounts"] if p["id"] == int(m.group(3))), None)
        if not period: return 404, {"error": "mount period not found"}
        if method == "PUT": period.update(mounted_at=body.get("mounted_at"), unmounted_at=body.get("unmounted_at"))
        elif method == "DELETE":
            s["mounts"].remove(period)
            # Its vinyl counts toward no stylus again.
            STYLUS_GAPS.append({"from":period["mounted_at"],"to":period["unmounted_at"],"vinyl_hours":period["vinyl_hours"]})
    else: return 404, {"error": "not found"}
    return (400, {"error": err}) if err else (200, stylus_inventory())

def recognition_providers():
    view = current_recognition_providers()
    if OLDER_BOARD:
        del view["follow_track_changes"]
    return view

def current_recognition_providers():
    if SETUP:
        # groove-identity before anything is configured: the built-ins listed, off.
        return {"chain_mode":"first_success","min_confidence":0.6,"offline":False,"suspended":False,"follow_track_changes":False,
            "cloud_status":"no_provider","custom_providers":[],"builtins":{},
            "chain":[{"id":"acrcloud","display_name":"ACRCloud","enabled":False,"configured":False},
                {"id":"audd","display_name":"AudD","enabled":False,"configured":False}]}
    return {"chain_mode":"first_success","min_confidence":0.6,"offline":False,"suspended":False,"follow_track_changes":False,
        "cloud_status":"on","custom_providers":[],
        "chain":[{"id":"acrcloud","display_name":"ACRCloud","enabled":True,"configured":True},
            {"id":"audd","display_name":"AudD","enabled":True,"configured":False},
            {"id":"local_index","display_name":"Local Index","enabled":True,"configured":True}],
        "builtins":{
            "acrcloud":{"name":"acrcloud","enabled":True,"host":"identify-eu-west-1.acrcloud.com",
                "api_key":"••••••••","api_secret":"••••••••","configured":True},
            "audd":{"name":"audd","enabled":True,"host":"","api_key":"","api_secret":"","configured":False}}}

def rig_equipment():
    return {"items":[{"id":"cd_player","label":"CD Player","backend":"broadlink",
        "actions":["power_toggle","play","pause","stop","next","previous","eject"],
        "role":"physical_media","physical_format":"cd","input_ids":["cd"],"has_remote":True}]}

def rig_status():
    return {"schema_version":1,
        "targets":[{"id":"amplifier","label":"Amplifier","backend":"broadlink",
            "capabilities":["power_toggle","volume_up","volume_down","next_input","prev_input","select_input"],
            "actions":{"power_toggle":{"learned":True},"volume_up":{"learned":True},
                "volume_down":{"learned":True},"next_input":{"learned":True},
                "prev_input":{"learned":True},"select_input":{"learned":True}}},
            {"id":"cd_player","label":"CD Player","backend":"broadlink",
            "capabilities":["power_toggle","play","pause","stop","next","previous","eject"],
            "actions":{"power_toggle":{"learned":True},"play":{"learned":True},
                "pause":{"learned":True},"stop":{"learned":False},
                "next":{"learned":False},"previous":{"learned":False},"eject":{"learned":False}}}],
        "amplifier":{"profile_id":"denon-pma","maker":"Denon","model":"PMA-600NE","input_mode":"discrete",
            "active_input_id":"phono","active_input_label":"Phono",
            "inputs":[{"id":"phono","label":"Phono","visible":True},
                {"id":"cd","label":"CD","visible":True},
                {"id":"airplay","label":"AirPlay","visible":True}],
            "power":rig_power()}}

def rig_power():
    """The amplifier's power: warming up until WARM_UP seconds after start, then on."""
    warm_until = START + WARM_UP
    if time.time() < warm_until:
        until = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(warm_until))
        return {"state":"warming_up","confidence":"high","method":"command_inference","warming_up_until":until}
    return {"state":"on","confidence":"high","method":"vu_probe"}

def stylus_catalog():
    return {"items":[
        {"id":9,"brand":"Ortofon","model":"2M Blue","stylus_profile":"Nude Elliptical",
            "min_hours":500,"max_hours":1000,"recommended_hours":800,"confidence":"low"},
        {"id":2,"brand":"Denon","model":"DL-103","stylus_profile":"Conical",
            "min_hours":300,"max_hours":500,"recommended_hours":500,"confidence":"medium"},
        {"id":6,"brand":"Audio-Technica","model":"AT-VM95ML","stylus_profile":"MicroLine",
            "min_hours":800,"max_hours":1200,"recommended_hours":1000,"confidence":"low"},
    ]}

# Fake groove-detector /capture/* behind /rig/capture/*: a quiet variable line
# out whose level follows the gain step (28 steps, -12..+30 dB, like oceano's
# USB card). Like the real meter, a gain change rescales the reading at once
# (no re-measuring); the live needle wobbles around the window level.
CAPTURE={"input_level":"fixed","step":5}
CAPTURE_TARGET={"too_low_below":0.035,"low_below":0.09,"high_above":0.40,"high_peak":0.89,"clip_peak":0.98}

def capture_band(rms,peak):
    t=CAPTURE_TARGET
    if peak>=t["clip_peak"]: return "clipping"
    if peak>=t["high_peak"] or rms>t["high_above"]: return "high"
    if rms<t["too_low_below"]: return "too_low"
    if rms<t["low_below"]: return "low"
    return "good"

def capture_suggest(step,rms,peak,band):
    # Same rule as groove-detector's level.Suggest.
    import math
    if band=="good" or rms<=0: return None
    t=CAPTURE_TARGET; target=math.sqrt(t["low_below"]*t["high_above"])
    delta=min(20*math.log10(target/rms),12.0)
    if peak>0: delta=min(delta,20*math.log10(0.8/peak))
    s=max(0,min(28,step+math.floor(delta/1.5)))
    return None if s==step else s

def capture_level():
    import math, random
    step=CAPTURE["step"]; db=-12+1.5*step
    rms=0.02*10**((db+4.5)/20); peak=min(1.0,rms*3.2)
    band=capture_band(rms,peak)
    prog={"band":band,"live_rms":round(rms*random.uniform(0.6,1.1),4),
        "rms_p95":round(rms,4),"peak_max":round(peak,4),
        "seconds":20.0,"min_seconds":5.0,"window_seconds":20.0,"target":CAPTURE_TARGET}
    if peak>0: prog["headroom_db"]=round(20*math.log10(1/peak),1)
    s=capture_suggest(step,rms,peak,band)
    if s is not None: prog["suggested_step"]=s
    return {"input_level":CAPTURE["input_level"],"gate":"programme",
        "gain":{"pct":round(step*100/28),"step":step,"max_step":28,"db":db,
            "db_per_step":1.5,"control":"Mic"},
        "programme":prog}

# "Add to library" suggestions (groove-catalog#24): recognized albums with no
# edition in the library yet. Accept/fork/dismiss resolve them in memory.
def sg_edition(src,rid,fmt,country,year,label,total,matched,cover,confirmed=False,reasons=()):
    return {"source":src,"release_id":rid,"artist":"Talking Heads","album":"Remain in Light",
        "release_format":fmt,"release_date":year,"country":country,"label":label,
        "artwork_url":"/catalog/artwork/tracks/%d"%(100+cover),"track_total":total,
        "confirmed":confirmed,"matched_tracks":matched,"score":50.0-len(rid),
        "reasons":list(reasons)}
SUGGESTIONS={1:{"id":1,"artist":"Talking Heads","album":"Remain in Light","status":"pending",
    "medium_hint":"vinyl","created_at":"2026-10-11T19:00:00Z","updated_at":"2026-10-11T19:20:00Z",
    "recognized_tracks":[{"track_id":104,"title":"Born Under Punches"},{"track_id":112,"title":"Crosseyed and Painless"},
        {"track_id":120,"title":"The Great Curve"}],
    "editions":[
        sg_edition("musicbrainz","mb-ril-cd","cd","US","1984","Sire",8,3,4,True,
            ("edition the play was confirmed on","3/3 recognized tracks on tracklist","played in tracklist order")),
        sg_edition("discogs","dg-ril-lp","vinyl","UK","1980","Sire",8,3,12,False,
            ("3/3 recognized tracks on tracklist","played in tracklist order","matches vinyl playback")),
        sg_edition("discogs","dg-ril-lp-us","vinyl","US","1980","Sire",8,3,20,False,("3/3 recognized tracks on tracklist",)),
        sg_edition("itunes","it-ril","digital","US","2006","Rhino",12,3,4,False,("3/3 recognized tracks on tracklist",)),
        sg_edition("musicbrainz","mb-ril-remaster","cd","EU","2006","Rhino",12,3,12,False,("3/3 recognized tracks on tracklist",)),
        sg_edition("discogs","dg-ril-cass","cassette","US","1980","Sire",8,2,20,False,("2/3 recognized tracks on tracklist",)),
        sg_edition("musicbrainz","mb-ril-jp","cd","JP","1989","Sire",8,3,4,False,("3/3 recognized tracks on tracklist",)),
    ]}}

def suggestion_view(sg,alts=5):
    out={k:v for k,v in sg.items() if k!="editions"}
    eds=sg["editions"]
    out["primary"]=eds[0] if eds else None
    rest=eds[1:]
    out["alternatives"]=rest[:alts]
    out["more_alternatives"]=max(0,len(rest)-alts)
    return out

def pending_suggestions(alts=5):
    return [suggestion_view(sg,alts) for sg in SUGGESTIONS.values() if sg["status"]=="pending"]

if os.environ.get("IDLE") == "1":
    SUGGESTIONS.clear()

ASSOC_AFTER = float(os.environ.get("ASSOC_AFTER", "0"))
FAIL_PREFIXES = [p for p in os.environ.get("FAIL_PREFIX", "").split(",") if p]

UPDATES = os.environ.get("UPDATES", "")
# groove-updater docs/contracts.md, "Release notes"; the second summary is as long as they go.
RELEASE_NOTES = """New
- Play Next: Tell Oceano which record goes on next.
  Start from its release page, or swipe in All Releases. The screen shows the
  record from the first sound. Oceano waits 5 minutes for it.
- Follow Skipped Tracks: It keeps up when you lift the needle and drop it on another track of the side.

Improved
- Search: Type the artist and album however you like.
  It answers within a few seconds, even when a music database is slow.
- Cover art: Sharper covers from Bluetooth.

Fixed
- Bluetooth: Notification sounds no longer wake the amplifier."""
PLAIN_NOTES = """Oceano 1.1

- Improved recognition of skipped tracks and of the next record
- Improved Bluetooth playback and cover art
- Bug fixes"""

def update_status_initial():
    s = {"preference": "ask_first", "time_zone": "", "phase": "idle",
         "installed": {"release": "2026.12.1", "components": [{"name": "groove-catalog", "version": "a1b2c3d"}]},
         "available": None, "approved_release": "",
         "last_check": {"at": "2026-12-14T11:02:00Z", "error": ""}, "last_result": None,
         "last_restore": None}
    if UPDATES == "unset":
        s.update(preference="unset", last_check=None)
    if UPDATES in ("available", "plain_notes"):
        s["available"] = {"release": "2026.12.2", "name": "1.1", "published_at": "2026-12-14T10:00:00Z",
            "notes": RELEASE_NOTES if UPDATES == "available" else PLAIN_NOTES, "security": UPDATES == "available",
            "components": ["groove-display"]}
    if UPDATES == "installed":
        s["preference"] = "automatic"
        s["last_result"] = {"release": "2026.12.1", "name": "1.1", "outcome": "installed", "at": "2026-12-15T02:14:00Z",
            "notes": RELEASE_NOTES, "error": ""}
    if UPDATES == "rolled_back":
        s["last_result"] = {"release": "2026.12.2", "outcome": "rolled_back", "at": "2026-12-15T02:14:00Z",
            "notes": "", "error": "groove-display did not come up"}
    return s

UPDATE_STATUS = update_status_initial()
# When the last whole backup was downloaded (groove-catalog's last_backup_at).
LAST_BACKUP_AT = None
# A restore taken: (when it ends, the last_restore it then reports); None otherwise.
RESTORE_PENDING = None
# Chosen: long enough to see "Restoring" on a phone, short enough to wait for.
RESTORE_SECONDS = 8

def restore_tick():
    """While a restore runs the phase reads restoring; once it ends, last_restore names it."""
    global RESTORE_PENDING
    if RESTORE_PENDING is None:
        return
    ends, result = RESTORE_PENDING
    if time.time() < ends:
        UPDATE_STATUS["phase"] = "restoring"
        return
    UPDATE_STATUS["phase"] = "idle"
    UPDATE_STATUS["last_restore"] = result
    RESTORE_PENDING = None

def now_utc(after_s=0):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + after_s))
# Release -> (remind, epoch seconds) of the last "put off" answer, as groove-updater keeps it.
UPDATE_PUT_OFF = {}

def update_awaiting(s):
    return s["preference"] == "ask_first" and bool(s["available"]) and not s["approved_release"]

def update_put_off(release, remind):
    UPDATE_PUT_OFF[release] = (remind, time.time())

def update_answer(s):
    """The status with the fields groove-updater derives on every answer."""
    restore_tick()
    awaiting = update_awaiting(s)
    put_off = s["available"] and UPDATE_PUT_OFF.get(s["available"]["release"])
    asked = not put_off or (put_off[0] == "tomorrow" and time.time() - put_off[1] >= 24 * 3600)
    return dict(s, awaiting_approval=awaiting, ask_user=awaiting and asked)

def update_route(method, path, body):
    """(status code, answer) for a /system/updates* request."""
    code, answer = update_route_raw(method, path, body)
    return code, update_answer(answer) if answer is UPDATE_STATUS else answer

def update_route_raw(method, path, body):
    if UPDATES == "off": return 503, {"error": "groove-updater is not running"}
    s = UPDATE_STATUS
    if method == "GET" and path == "/system/updates": return 200, s
    if method == "PUT" and path == "/system/updates/preference":
        if body.get("preference") not in ("automatic", "ask_first"):
            return 400, {"error": "preference must be automatic or ask_first"}
        s["preference"] = body["preference"]; return 200, s
    if method == "PUT" and path == "/system/updates/time_zone":
        if not body.get("time_zone"): return 400, {"error": "time_zone must name a zone"}
        s["time_zone"] = body["time_zone"]; return 200, s
    if s["preference"] == "unset": return 409, {"error": "no update preference set yet"}
    if method == "POST" and path == "/system/updates/check":
        s["last_check"] = {"at": now_utc(), "error": ""}
        return 202, s
    if method == "POST" and path == "/system/updates/approval":
        if not s["available"] or body.get("release") != s["available"]["release"]:
            return 409, {"error": "that release is not the available one"}
        s.update(approved_release=body["release"], phase="waiting_for_idle"); return 200, s
    if method == "DELETE" and path == "/system/updates/approval":
        if s["approved_release"]: update_put_off(s["approved_release"], "tomorrow")
        s.update(approved_release="", phase="idle"); return 200, s
    if method == "POST" and path == "/system/updates/reminder":
        remind = body.get("remind")
        if remind not in ("tomorrow", "never"): return 400, {"error": "remind must be tomorrow or never"}
        if not update_awaiting(s) or body.get("release") != s["available"]["release"]:
            return 409, {"error": "that release is not awaiting approval"}
        if remind == "never" and s["available"]["security"]:
            return 409, {"error": "a security release can't be put off for good"}
        update_put_off(body["release"], remind); return 200, s
    return 404, {"error": "not found"}


def identify_search():
    """Two editions of each album, as a release search finds them. Like groove-catalog,
    only the first hit carries a tracklist: the others are looked up through prefill."""
    hits = []
    for i, (artist, album, title, _) in enumerate(ARTISTS):
        for k, (fmt, country) in enumerate((("vinyl", "GB"), ("cd", "DE"))):
            hit = {"source": ["musicbrainz", "discogs"][k], "artist": artist, "title": title, "album": album,
                "recording_id": "rec-%d" % i, "release_id": "rel-%d-%s" % (i, fmt), "release_format": fmt,
                "release_date": "19%d-01-01" % (80 + i), "country": country, "label": "Mock Records",
                "artwork_url": "/catalog/artwork/tracks/%d" % (100 + i)}
            if not hits:
                hit["tracklist"] = [{"ordinal": t + 1, "position": "A%d" % (t + 1), "title": "Track %d" % (t + 1),
                    "duration_ms": 200000 + t * 9000} for t in range(8)]
            hits.append(hit)
    return {"items": hits}


def prefill(hit):
    """The edition a hit names, with its tracklist. Alternate releases have a track with no
    time, as many providers' editions do; the second it takes is a provider's lookup."""
    time.sleep(1)
    timed = sum(map(ord, hit.get("release_id") or "")) % 2 == 0
    tracklist = [{"ordinal": t + 1, "position": "A%d" % (t + 1), "title": "Track %d" % (t + 1),
        "duration_ms": 200000 if timed or t < 3 else None} for t in range(6)]
    return {"release": {"id": 0, "job_id": 0, "status": "", "artist": hit.get("artist"), "album": hit.get("album"),
        "release_format": hit.get("release_format"), "country": hit.get("country"), "tracklist": tracklist}}


class H(http.server.BaseHTTPRequestHandler):
    def _rig_proxied(self):
        """Forwards a /rig/* request to RIG_URL when set; True when it did."""
        if not RIG_URL or not self.path.startswith("/rig/") or self.path.startswith("/rig/capture/"):
            return False
        import urllib.request, urllib.error
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else None
        req = urllib.request.Request(RIG_URL + self.path[len("/rig"):], data=body, method=self.command,
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=40) as r:
                code, data = r.status, r.read()
        except urllib.error.HTTPError as e:
            code, data = e.code, e.read()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        return True

    def log_message(self,fmt,*a):
        if os.environ.get("MOCK_LOG") == "1": print("%.1f" % (time.time() - START), fmt % a, flush=True)

    def _failing(self):
        """FAIL_PREFIX: a write the scenario makes fail, as a board that didn't answer."""
        if any(self.path.startswith(p) for p in FAIL_PREFIXES):
            self._json({"error": "the board did not answer in time"}, 502)
            return True
        return False
    def _json(self,obj,code=200):
        b=json.dumps(obj).encode(); self.send_response(code)
        self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(b)))
        self.end_headers(); self.wfile.write(b)
    def _updates(self):
        """Answers a /system/updates* request; False for any other path."""
        path = urlparse(self.path).path
        if not path.startswith("/system/updates"): return False
        body = self._body() if self.command in ("POST", "PUT") else {}
        code, answer = update_route(self.command, path, body)
        self._json(answer, code); return True
    def _stylus(self):
        """Answers a stylus request (stylus_route); False for any other path."""
        if not urlparse(self.path).path.startswith(("/catalog/stylus", "/catalog/styli")): return False
        body =self._body() if self.command in ("POST", "PUT") else {}
        routed = stylus_route(self.command, urlparse(self.path).path, body)
        if routed is None: return False
        self._json(routed[1], routed[0]); return True
    def _logs(self):
        """GET /system/logs: groove-updater's support log, a gzip file; the updater's
        absence answers as on /system/updates (UPDATES=off 503)."""
        if urlparse(self.path).path != "/system/logs": return False
        if UPDATES == "off": self._json({"error": "groove-updater is not running"}, 503); return True
        import gzip
        b = gzip.compress(b"==== groove-updater status ====\n{\"phase\": \"idle\"}\n\n==== journalctl ====\nmock journal line\n")
        self.send_response(200); self.send_header("Content-Type", "application/gzip")
        self.send_header("Content-Disposition", "attachment; filename=oceano-mock-%s.log.gz" % time.strftime("%Y%m%d-%H%M%S", time.gmtime()))
        self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b); return True
    def _raw_body(self):
        """The request body as bytes: by Content-Length, or chunked as OkHttp streams a file."""
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            out = b""
            while True:
                size = int(self.rfile.readline().strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline(); return out
                out += self.rfile.read(size); self.rfile.readline()
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))
    def _board_name(self):
        """GET/PUT /system/name, the board's name; "Oceano Taken" is another board's."""
        global BOARD_NAME
        if urlparse(self.path).path != "/system/name" or self.command not in ("GET", "PUT"): return False
        if self.command == "PUT":
            name = self._body().get("name", "").strip()
            if len(name.encode()) > 50:
                self._json({"error": "This name is too long. Use at most 50 letters; accented ones count double."}, 422); return True
            if name == "Oceano Taken":
                self._json({"error": "Another Oceano on your network already has this name."}, 409); return True
            BOARD_NAME = name
        self._json({"name": BOARD_NAME or "Oceano mock", "default_name": "Oceano mock"}); return True
    def _backup(self):
        """The backup routes (groove-system docs/backup.md); False for any other path."""
        global LAST_BACKUP_AT, RESTORE_PENDING
        path = urlparse(self.path).path
        if self.command == "GET" and path == "/system/backup":
            self._json({"last_backup_at": LAST_BACKUP_AT}); return True
        if self.command == "GET" and path == "/system/backup/download":
            import io, tarfile
            stamp = time.strftime("%Y%m%d-%H%M", time.gmtime())
            buf = io.BytesIO()
            with tarfile.open(fileobj=buf, mode="w:gz") as tar:
                meta = json.dumps({"format": 1, "created_at": now_utc(), "hostname": "oceano-mock",
                                   "release": UPDATE_STATUS["installed"]["release"], "catalog_schema": 16}).encode()
                info = tarfile.TarInfo("backup.json"); info.size = len(meta)
                tar.addfile(info, io.BytesIO(meta))
            b = buf.getvalue()
            self.send_response(200); self.send_header("Content-Type", "application/gzip")
            self.send_header("Content-Disposition", "attachment; filename=oceano-backup-oceano-mock-%s.tar.gz" % stamp)
            self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
            LAST_BACKUP_AT = now_utc(); return True
        if self.command == "POST" and path == "/system/restore":
            self._raw_body()
            if UPDATES == "off": self._json({"error": "groove-updater is not running"}, 503); return True
            RESTORE_PENDING = (time.time() + RESTORE_SECONDS,
                               {"at": now_utc(), "outcome": "restored", "created_at": LAST_BACKUP_AT or now_utc()})
            self._json(update_answer(UPDATE_STATUS), 202); return True
        return False
    def do_GET(self):
        if self._rig_proxied(): return
        if self._updates(): return
        if self._stylus(): return
        if self._logs(): return
        if self._backup(): return
        if self._board_name(): return
        p=urlparse(self.path); path=p.path
        m=re.match(r"/catalog/artwork/tracks/(\d+)",path)
        if m:
            b=COVERS[int(m.group(1))%len(COVERS)]
            self.send_response(200); self.send_header("Content-Type","image/png"); self.send_header("Content-Length",str(len(b)))
            self.end_headers(); self.wfile.write(b); return
        if path=="/status":
            status = {"playback":{"active":os.environ.get("IDLE") != "1","epoch":5001,"track_id":100,
                "artist":"Midnight Oil","title":"The Dead Heart","album":"Diesel and Dust",
                "source":"acrcloud","position_ms":74000,"duration_ms":275000,"confidence":0.95,
                "artwork_url":"/catalog/artwork/tracks/100","media_format":"vinyl"},
                "catalog_schema_version":7,"catalog_db_path":"/var/lib/groove-catalog/catalog.db",
                "enricher_chain":["musicbrainz","discogs","itunes"]}
            if SETUP=="new":
                del status["enricher_chain"]  # groove-catalog omits it when empty
            if EDITION_QUESTION_OPEN:
                status["edition_question"] = edition_question()
            if EDITION_NOTICE_STANDS:
                status["edition_notice"] = edition_notice()
            if NEXT_RECORD:
                status["next_record"] = NEXT_RECORD
            if TRACK_CHANGING:
                status["track_changing"] = True
            return self._json(status)
        if path=="/catalog/plays":
            return self._json({"items":[play(i) for i in range(24)],"page":1,"limit":50,"total":24,"total_pages":1})
        if path=="/catalog/tracks":
            return self._json({"items":[track(i) for i in range(24)],"page":1,"limit":50,"total":24,"total_pages":1})
        m=re.match(r"/catalog/tracks/(\d+)/profile",path)
        if m:
            i=int(m.group(1))-100
            return self._json({"track":track(max(0,i)),"fingerprints":[{"id":1,"track_id":100+i,"fingerprint_version":"v2","fingerprint_hash":"abc","offset_ms":0}],"plays":[play(i),play(i+1)]})
        m=re.match(r"/catalog/tracks/(\d+)$",path)
        if m: return self._json(track(int(m.group(1))-100))
        if path=="/catalog/library/suggestions":
            alts=int(parse_qs(p.query).get("alternatives",["5"])[0])
            items=pending_suggestions(alts)
            return self._json({"suggestions":items,"pending":len(items)})
        m=re.match(r"/catalog/library/suggestions/(\d+)$",path)
        if m:
            sg=SUGGESTIONS.get(int(m.group(1)))
            if not sg: return self._json({"error":"not found"},404)
            return self._json(suggestion_view(sg,int(parse_qs(p.query).get("alternatives",["5"])[0])))
        if path=="/catalog/releases":
            return self._json({"releases":[release(i) for i in range(12)]})
        if path=="/catalog/enrich/jobs":
            return self._json([{"id":700+i,"listener_epoch":5000+i,"track_id":100+i,
                "isrc":"GBAAA00000%02d"%i,"artist":ARTISTS[i%len(ARTISTS)][0],"title":ARTISTS[i%len(ARTISTS)][2],
                "album":ARTISTS[i%len(ARTISTS)][1],"status":["complete","pending","failed","enriching"][i%4]} for i in range(6)])
        m=re.match(r"/catalog/enrich/jobs/(\d+)",path)
        if m:
            i=int(m.group(1))-700
            rels=[{"id":800+i*2+k,"job_id":700+i,"status":"pending","source":["musicbrainz","discogs"][k%2],
                "release_id":"r%d"%k,"artist":ARTISTS[i%len(ARTISTS)][0],"title":ARTISTS[i%len(ARTISTS)][2],
                "album":ARTISTS[i%len(ARTISTS)][1],"release_format":["vinyl","cd"][k%2],"release_date":"1987-03-0%d"%(k+1),
                "artwork_url":"/catalog/artwork/tracks/%d"%(100+i),
                "tracklist":[{"position":"A%d"%(t+1),"ordinal":t+1,"title":"Track %d"%(t+1),"duration_ms":200000+t*9000} for t in range(8)]} for k in range(2)]
            return self._json({"job":{"id":700+i,"listener_epoch":5000+i,"artist":ARTISTS[i%len(ARTISTS)][0],
                "title":ARTISTS[i%len(ARTISTS)][2],"album":ARTISTS[i%len(ARTISTS)][1],"status":"complete","isrc":"GBAAA0000010"},"releases":rels})
        if path=="/catalog/identify/search":
            return self._json(identify_search())
        if path=="/catalog/tracks/pending-release":
            return self._json({"items":[]})
        if path=="/catalog/plays/pending-association":
            n = 3 if time.time() - START >= ASSOC_AFTER else 0
            return self._json({"items":[{"listener_epoch":6000+i,"started_at":"2026-07-12T17:0%d:00Z"%i,
                "failure_reason":"no_match","suggested_track_id":100+i,"suggested_artist":ARTISTS[i%len(ARTISTS)][0],
                "suggested_title":ARTISTS[i%len(ARTISTS)][2],"suggested_album":ARTISTS[i%len(ARTISTS)][1]} for i in range(n)],"total":n})
        if path=="/enrich/providers" and SETUP=="new":
            return self._json({"order":["musicbrainz","discogs","itunes"],"chain":[
                {"id":"musicbrainz","display_name":"MusicBrainz","enabled":False,"configured":False},
                {"id":"discogs","display_name":"Discogs","enabled":False,"configured":False},
                {"id":"itunes","display_name":"iTunes Search","enabled":False,"configured":True}]})
        if path=="/enrich/providers":
            return self._json({"order":["musicbrainz","discogs","itunes"],"chain":[
                {"id":"musicbrainz","display_name":"MusicBrainz","enabled":True,"configured":True},
                {"id":"discogs","display_name":"Discogs","enabled":True,"configured":True},
                {"id":"itunes","display_name":"iTunes","enabled":False,"configured":False}]})
        if path=="/rig/status":
            return self._json(rig_status())
        if path=="/rig/equipment":
            return self._json(rig_equipment())
        if path=="/rig/capture/level":
            return self._json(capture_level())
        if path=="/identity/recognition/providers":
            return self._json(recognition_providers())
        m=re.match(r"/rig/sessions/(.+)",path)
        if m:
            return self._json({"id":m.group(1),"kind":"learn","status":"success",
                "backend":"broadlink","target_id":"cd_player","action":"stop"})
        self._json({"error":"not found"},404)
    def do_POST(self):
        if self._failing(): return
        if self._rig_proxied(): return
        if self._updates(): return
        if self._stylus(): return
        if self._backup(): return
        global EDITION_QUESTION_OPEN, EDITION_NOTICE_STANDS
        if self.path=="/catalog/user-releases/prefill-from-search": return self._json(prefill(self._body()))
        if self.path in ("/identity/album-programme/choose-edition", "/identity/album-programme/dismiss-edition-question"):
            EDITION_QUESTION_OPEN = EDITION_NOTICE_STANDS = False
            self.send_response(204); self.end_headers(); return
        m=re.match(r"/catalog/library/suggestions/(\d+)/(accept|fork|dismiss)",self.path)
        if m:
            sg=SUGGESTIONS.get(int(m.group(1)))
            if not sg: return self._json({"error":"not found"},404)
            if sg["status"]!="pending": return self._json({"error":"library suggestion is not pending"},409)
            body=self._body(); action=m.group(2)
            ed=next((e for e in sg["editions"] if e["source"]==body.get("source") and e["release_id"]==body.get("release_id")),sg["editions"][0])
            draft={"id":990,"job_id":7990,"status":"pending","source":"user","release_id":"user-%s"%ed["release_id"],
                "artist":ed["artist"],"album":ed["album"],"title":ed["album"],"release_format":ed["release_format"],
                "release_date":ed["release_date"],"country":ed["country"],"label":ed["label"],"artwork_url":ed["artwork_url"],
                "tracklist":[{"position":str(t+1),"ordinal":t+1,"title":"Track %d"%(t+1),"duration_ms":200000+t*9000} for t in range(ed["track_total"])]}
            if action=="fork":
                return self._json({"draft":draft,"job":{"id":7990,"listener_epoch":1000000000001,"artist":ed["artist"],
                    "album":ed["album"],"title":ed["album"],"status":"complete"},"track_id":0})
            sg["status"]="accepted" if action=="accept" else "dismissed"
            if action=="accept":
                draft["status"]="confirmed"
                return self._json({"suggestion":suggestion_view(sg),"release":draft})
            return self._json(suggestion_view(sg))
        if self.path.startswith("/rig/targets/") and "/actions/" in self.path:
            return self._json(rig_status())
        if self.path=="/rig/observe/power/ensure_on":
            return self._json({"state":"on","confidence":"high","method":"vu_probe"})
        if self.path=="/rig/observe/power/ensure_off":
            return self._json({"state":"off","confidence":"high","method":"vu_probe"})
        if self.path=="/rig/runtime/active_input":
            return self._json({"input_id":"phono","input_label":"Phono"})
        if self.path=="/rig/sessions/learn":
            return self._json({"id":"sess-1","kind":"learn","status":"success",
                "backend":"broadlink","target_id":"cd_player","action":"stop"},202)
        if self.path=="/rig/equipment":
            return self._json({"id":"new_device","label":"New Device","backend":"broadlink",
                "actions":["power_toggle"],"role":"physical_media","physical_format":"cd",
                "has_remote":True},201)
        self._json({"ok":True})
    def _body(self):
        n=int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")
    def do_PUT(self):
        if self._failing(): return
        if self._rig_proxied(): return
        if self._updates(): return
        if self._board_name(): return
        if self._stylus(): return
        if self.path=="/rig/capture/input-level":
            to=self._body().get("input_level","fixed"); frm=CAPTURE["input_level"]
            restored=False
            if to!=frm:
                # Each mode keeps its own gain, like the real detector.
                CAPTURE[frm+"_step"]=CAPTURE["step"]
                if to+"_step" in CAPTURE and CAPTURE[to+"_step"]!=CAPTURE["step"]:
                    CAPTURE["step"]=CAPTURE[to+"_step"]; restored=True
                CAPTURE["input_level"]=to
            return self._json({"input_level":to,"capture_gain_pct":round(CAPTURE["step"]*100/28),"gain_restored":restored})
        if self.path=="/rig/capture/gain":
            step=int(self._body().get("capture_gain_step",CAPTURE["step"]))
            if not 0<=step<=28: return self._json({"error":"capture_gain_step must be 0–28"},400)
            CAPTURE["step"]=step; g=capture_level()["gain"]
            return self._json({"capture_gain_pct":g["pct"],"capture_gain_step":step,
                "capture_gain_max_step":28,"capture_gain_db":g["db"],"capture_gain_control":"Mic"})
        if self.path.startswith("/identity/recognition/providers"):
            return self._json(recognition_providers())
        if self.path=="/identity/album-programme/next-record":
            return self._arm_next_record(self._body())
        self._json({"ok":True})
    def _arm_next_record(self, body):
        global NEXT_RECORD
        if os.environ.get("IDLE") != "1":
            return self._json({"error":"A record is playing. Say which record goes on next once it has stopped."},409)
        i=int(str(body.get("release_id","rel-0")).replace("rel-","") or 0)
        r=release(i); ordinal=int(body.get("ordinal",1))
        NEXT_RECORD={"source":body.get("source"),"release_id":body.get("release_id"),"ordinal":ordinal,
            # groove-identity waits nextrecord.Lifetime (5 min) from the arm.
            "armed_at":now_utc(),"expires_at":now_utc(300),
            "artist":r["artist"],"album":r["album"],"artwork_url":r["artwork_url"],
            "position":"B1" if ordinal>1 else "A1","title":"Track %d"%ordinal}
        return self._json(NEXT_RECORD)
    def do_PATCH(self):
        if self._failing(): return
        if self._rig_proxied(): return
        if self.path.startswith("/identity/recognition/providers/"):
            return self._json(recognition_providers())
        self._json(track(0))
    def do_DELETE(self):
        if self._failing(): return
        if self._rig_proxied(): return
        if self._updates(): return
        if self._stylus(): return
        if self.path=="/identity/album-programme/next-record":
            global NEXT_RECORD
            NEXT_RECORD = None
            self.send_response(204); self.end_headers(); return
        self._json({"ok":True})

# Threaded: the app fires several requests at once (and URLSession may hold
# an idle connection open), which a single-threaded server serialises into a
# screen full of "Loading…".
socketserver.ThreadingTCPServer.allow_reuse_address=True
socketserver.ThreadingTCPServer.daemon_threads=True
with socketserver.ThreadingTCPServer(("127.0.0.1",7073),H) as s:
    print("mock catalog on :7073"); s.serve_forever()
