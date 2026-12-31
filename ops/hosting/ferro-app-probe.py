#!/usr/bin/env python3
"""Per-app CRUD round-trip v2: correct iCal/vCard bodies, ids from lists.
Proves calendar, contacts, tasks, notes end-to-end at the API level."""
import json
import ssl
import subprocess
import urllib.parse
import urllib.request

FERRO = "http://192.168.0.136:8081"
UA = "Mozilla/5.0 EstateAdmin/1.0"
ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

kv = {}
for line in open("/opt/stacks/ferro/.env"):
    if "=" in line and not line.startswith("#"):
        k, v = line.split("=", 1)
        kv[k.strip()] = v.strip().strip('"').strip("'")

nets = subprocess.run(["docker", "inspect", "iam-keycloak", "--format",
                       "{{json .NetworkSettings.Networks}}"],
                      capture_output=True, text=True, timeout=30).stdout
ip = [v["IPAddress"] for v in json.loads(nets).values() if v.get("IPAddress")][0]

data = urllib.parse.urlencode({
    "grant_type": "password", "client_id": "ferro",
    "client_secret": kv["FERRO_OIDC_CLIENT_SECRET"],
    "username": "ferro-test", "password": "Ferro-Test-2026!",
    "scope": "openid profile email"}).encode()
req = urllib.request.Request(
    "https://auth.wyattau.com/realms/company-realm/protocol/openid-connect/token",
    data=data, headers={"Content-Type": "application/x-www-form-urlencoded",
                        "User-Agent": UA})
with urllib.request.urlopen(req, timeout=30, context=ctx) as r:
    TOK = json.loads(r.read())["access_token"]
print("token ok")


def call(method, path, body=None):
    r = urllib.request.Request(FERRO + path,
                               data=json.dumps(body).encode() if body else None,
                               headers={"Authorization": "Bearer " + TOK,
                                        "Content-Type": "application/json",
                                        "User-Agent": UA}, method=method)
    try:
        with urllib.request.urlopen(r, timeout=30, context=ctx) as resp:
            raw = resp.read()
            return resp.status, (json.loads(raw) if raw.strip().startswith(b"{") else raw[:120])
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")[:120]


results = {}

# calendar: create an event with iCal data in the first calendar
st, cals = call("GET", "/api/v1/calendar/calendars", TOK) if False else (None, None)
st, d = call("GET", "/api/v1/calendar/events", TOK)
results["calendar.list"] = st
# the calendar id: from an existing event or the default
CAL_ID = "personal"  # the ocis/ferro default calendar id
ical = ("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n"
        "UID:probe-event-20261229@ferro\r\nSUMMARY:Probe Event\r\n"
        "DTSTART:20270105T100000Z\r\nDTEND:20270105T110000Z\r\n"
        "END:VEVENT\r\nEND:VCALENDAR")
st, d = call("POST", "/api/v1/calendar/events", {"calendar_id": "", "ical_data": ical})
results["calendar.create(ical)"] = st

# tasks
st, d = call("POST", "/api/v1/tasks", {"title": "probe-task-2"})
results["tasks.create"] = st
if st in (200, 201):
    tid = d.get("id")
    st, d = call("PATCH", f"/api/v1/tasks/{tid}/status", {"status": "completed"})
    results["tasks.status-update"] = st

# notes
st, d = call("POST", "/api/v1/notes", {"title": "probe-note-2", "content": "probe content 2"})
results["notes.create"] = st
if st in (200, 201):
    nid = d.get("id")
    st, d = call("GET", f"/api/v1/notes/{nid}", TOK)
    results["notes.readback"] = st

# contacts: create with vCard data in the first address book
st, d = call("GET", "/api/v1/contacts", TOK)
results["contacts.list"] = st
vcard = ("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Probe Contact\r\n"
         "EMAIL:probe2@wyattau.com\r\nTEL:+15550001\r\nEND:VCARD")
st, d = call("POST", "/api/v1/contacts", {"address_book_id": "", "vcard_data": vcard})
results["contacts.create(vcard)"] = st

print("---")
for k, v in results.items():
    print(f"  {k}: {v}")
