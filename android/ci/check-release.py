#!/usr/bin/env python3
"""What can be proved about a release APK without a phone (the APK cannot be launched on the machines that build it).

    python3 ci/check-release.py <apk> <mapping.txt> <BuildConfig.java> [--engine-url=URL --token=TOKEN | --expect-empty]

Run from android/. It checks, and exits 1 with a list when anything fails:
  * the merged manifest: exactly the app's three permissions plus androidx's own signature permission, no debuggable,
    allowBackup="false", versionName 1.0.0, a launcher label and icons;
  * strings.json is a zip entry of the APK, where Strings.load() reads it from;
  * the release dex (names restored with R8's mapping): the serializer of every ClientMsg / ServerMsg message, the Room
    database and its generated classes, the DataStore classes and OkHttp's WebSocket survived shrinking;
  * the address and the token: BuildConfig.java (what the build compiled) holds exactly the two given values, or two
    empty strings with --expect-empty; with values, each also appears as a whole string of the dex (R8 inlines the
    constants and drops the class). With --expect-empty no dex string is a wss:// address ending /v1/session.
Values are never printed, only whether they matched.
"""
import argparse
import glob
import os
import re
import shutil
import struct
import subprocess
import sys
import zipfile

PERMISSIONS = {
    "android.permission.INTERNET",
    "android.permission.RECORD_AUDIO",
    "android.permission.MODIFY_AUDIO_SETTINGS",
    # androidx.core's own signature permission for dynamic receivers (ruling A24).
    "org.emdatra.tercuman.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
}
OTHER_CLASSES = [
    "org.emdatra.tercuman.core.Wire",
    "org.emdatra.tercuman.data.HistoryDb",
    "org.emdatra.tercuman.data.HistoryDb_Impl",
    "org.emdatra.tercuman.data.HistoryDao_Impl",
    "org.emdatra.tercuman.data.DataStoreSettingsStore",
    "androidx.room.RoomDatabase",
    "androidx.room.InvalidationTracker",
    "androidx.datastore.core.DataStoreImpl",
    "androidx.datastore.preferences.core.MutablePreferences",
    "okhttp3.internal.ws.RealWebSocket",
]

problems = []


def check(ok, what):
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        problems.append(what)


def apkanalyzer():
    found = shutil.which("apkanalyzer")
    if found:
        return found
    home = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or "/opt/android-sdk"
    candidates = sorted(glob.glob(os.path.join(home, "cmdline-tools", "*", "bin", "apkanalyzer")))
    if not candidates:
        sys.exit("check-release: apkanalyzer not found (put cmdline-tools on PATH or set ANDROID_HOME)")
    return candidates[-1]


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def protocol_messages():
    """(serializer classes, other classes) every ClientMsg / ServerMsg subtype needs, read from Protocol.kt."""
    here = os.path.dirname(os.path.abspath(__file__))
    source = open(os.path.join(here, "..", "core/src/main/kotlin/org/emdatra/tercuman/core/Protocol.kt"), encoding="utf-8").read()
    names = []
    for parent in ("ServerMsg", "ClientMsg"):
        body = re.search(r"sealed interface %s \{(.*?)\n\}\n" % parent, source, re.S).group(1)
        found = re.findall(r"@SerialName\([^)]*\)\s+(data class|data object|class|object)\s+(\w+)", body)
        # Never vacuous: as many messages as the body declares types (every declaration here starts a line with
        # "data class", "data object", "class" or "object" after its annotations), and at least one.
        declared = len(re.findall(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:data class|data object|class|object)\s+\w+", body, re.M))
        if not found or len(found) != declared:
            sys.exit("check-release: Protocol.kt: %s has %d message types the pattern reads, %d declared" % (parent, len(found), declared))
        names.extend((parent, kind, name) for kind, name in found)
    return names


def dex_strings(apk):
    """Every string of every classes*.dex of the APK."""
    strings = set()
    with zipfile.ZipFile(apk) as z:
        for entry in z.namelist():
            if not re.fullmatch(r"classes\d*\.dex", entry):
                continue
            data = z.read(entry)
            size, offset = struct.unpack_from("<II", data, 0x38)
            for i in range(size):
                (position,) = struct.unpack_from("<I", data, offset + 4 * i)
                while data[position] & 0x80:  # the length, as a uleb128
                    position += 1
                end = data.index(b"\0", position + 1)
                strings.add(data[position + 1:end].decode("utf-8", "replace"))
    return strings


def build_config_value(text, name):
    found = re.search(r'String %s = "((?:[^"\\]|\\.)*)";' % name, text)
    if not found:
        return None
    return re.sub(r"\\(.)", r"\1", found.group(1))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("apk")
    parser.add_argument("mapping")
    parser.add_argument("build_config")
    parser.add_argument("--engine-url")
    parser.add_argument("--token")
    parser.add_argument("--expect-empty", action="store_true")
    args = parser.parse_args()
    if args.expect_empty == bool(args.engine_url or args.token) or bool(args.engine_url) != bool(args.token):
        parser.error("give --engine-url and --token together, or --expect-empty")
    tool = apkanalyzer()

    manifest = run(tool, "manifest", "print", args.apk)
    found = set(re.findall(r'<uses-permission(?:-sdk-23)?\s+android:name="([^"]+)"', manifest))
    check(found == PERMISSIONS, "the manifest asks for exactly the three permissions and androidx's signature permission")
    check("android:debuggable" not in manifest, "the manifest has no debuggable")
    check('android:allowBackup="false"' in manifest, 'allowBackup="false"')
    check(re.search(r'android:versionName="1\.0\.0"', manifest) is not None, "versionName 1.0.0")
    check(re.search(r"<application[^>]*android:label=", manifest) is not None, "the application has a label")
    check(re.search(r"<application[^>]*android:icon=", manifest) is not None
          and re.search(r"<application[^>]*android:roundIcon=", manifest) is not None, "the application has an icon and a round icon")

    with zipfile.ZipFile(args.apk) as z:
        check("strings.json" in z.namelist(), "strings.json (the app's copy of the interface text) is in the APK")

    listing = run(tool, "dex", "packages", "--defined-only", "--proguard-mappings", args.mapping, args.apk)
    classes = {line.split()[-1] for line in listing.splitlines() if line.startswith("C ")}
    base = "org.emdatra.tercuman.core."
    for parent in ("ServerMsg", "ClientMsg"):
        check(base + parent in classes, parent + " is in the dex")
    for parent, kind, name in protocol_messages():
        wanted = [base + parent + "$" + name]
        if kind in ("data class", "class"):
            wanted.append(base + parent + "$" + name + "$$serializer")
        missing = [w for w in wanted if w not in classes]
        check(not missing, "%s.%s%s" % (parent, name, "" if not missing else " is missing: " + ", ".join(missing)))
    for name in OTHER_CLASSES:
        check(name in classes, name + " is in the dex")

    config = open(args.build_config, encoding="utf-8").read()
    url, token = build_config_value(config, "ENGINE_URL"), build_config_value(config, "APP_TOKEN")
    strings = dex_strings(args.apk)
    if args.expect_empty:
        check(url == "", "BuildConfig.ENGINE_URL is empty")
        check(token == "", "BuildConfig.APP_TOKEN is empty")
        check(not any(s.startswith("wss://") and s.endswith("/v1/session") for s in strings), "no engine address in the dex")
    else:
        check(url == args.engine_url, "BuildConfig.ENGINE_URL is exactly the address given")
        check(token == args.token, "BuildConfig.APP_TOKEN is exactly the token given")
        check(args.engine_url in strings, "the address is a whole string of the dex")
        # R8 folds the constant into the transport's header value, "Bearer " + token.
        check(args.token in strings or "Bearer " + args.token in strings,
              "the token is a whole string of the dex (alone or as the whole of 'Bearer <token>')")

    if problems:
        print("check-release: %d checks failed" % len(problems))
        sys.exit(1)
    print("check-release: all checks passed")


main()
