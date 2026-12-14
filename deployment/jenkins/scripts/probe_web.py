"""Jenkins-only checks against compiled web bundles, using fresh Chromium storage."""
import argparse
import json
import sys
import threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

ARTIFACTS = Path("verification")
APPS = ("editor", "planner", "portal")


class QuietServer(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def seed(app, version, chinese):
    settings = {"offline_mode": True, "theme_mode": "D" if chinese else "L",
                "locale": "zh" if chinese else "en"}
    stats = {"onboarding_seen": True, "install_hint_dismissed": True, "last_seen_version": version}
    notes = [
        ("The architecture of a leaf", "A leaf uses a branching network of veins to carry water. "
         "The smallest veins form loops, so water can take another route if one is damaged. #Botany"),
        ("Field notes", "On the walk home I noticed how the veins meet at the edge of a maple leaf. #Botany"),
        ("Where shade changes the understory", "Look for the line between the shade of a tree and the surrounding grass."),
    ]
    rows = [{
        "id": -i, "client_draft_id": f"{app}-fixture-{i}", "is_local_draft": True,
        "title": title, "content": f"# {title}\n\n{body}", "is_public": False,
        "metadata_json": '{"format":"post"}' if i == 2 else "{}",
        "last_edit": f"2026-11-0{5-i}T12:15:00Z",
    } for i, (title, body) in enumerate(notes, 1)]
    return {f"flutter.notechondria.{app}.{key}": json.dumps(json.dumps(value))
            for key, value in {"local_settings": settings, "local_stats": stats, "local_drafts": rows}.items()}


def read_semantics(page):
    return page.locator("flt-semantics").evaluate_all("""nodes => nodes.map(
        n => [n.innerText, n.getAttribute('aria-label'), n.getAttribute('title')].filter(Boolean).join(' ')
    ).join('\\n')""")


def exercise_library(page, label):
    def tap(title):
        page.get_by_role("button", name=title, exact=True).first.tap(timeout=4500)
        page.wait_for_timeout(330)

    try:
        tap("Bookmark")
        tap("Bookmarks")
        text = read_semantics(page)
        if "The architecture of a leaf" not in text or "Remove bookmark" not in text:
            raise RuntimeError("saved item missing from Bookmarks")
        tap("History")
        if "Notes and posts you open" not in read_semantics(page):
            raise RuntimeError("saving an item should leave history empty")
        tap("Topics")
        if "Botany" not in read_semantics(page):
            raise RuntimeError("missing automatic topic")
        title = "The architecture of a leaf"
        entry = page.locator("flt-semantics").filter(has_text=title).last
        if not entry.count():
            entry = page.locator('flt-semantics[aria-label*="The architecture of a leaf"]').last
        entry.tap(timeout=5000)
        page.wait_for_timeout(600)
        text = read_semantics(page)
        if title not in text or "branching network" not in text or "local-folder" in text:
            raise RuntimeError("the reader did not expose the article")
        page.screenshot(path=ARTIFACTS / f"{label}-reader.png")
        tap("Back")
        tap("History")
        if title not in read_semantics(page):
            raise RuntimeError("opening the article did not update history")
        tap("Pause history")
        tap("Remove from history")
        tap("Bookmarks")
        if title not in read_semantics(page):
            raise RuntimeError("removing history removed a bookmark")
        tap("Remove bookmark")
        if "Bookmark a note or post" not in read_semantics(page):
            raise RuntimeError("the removed bookmark is still listed")
        print("Verified", label, "bookmark, topics, reader, history and independent removal")
    except Exception:
        print("Controls:", page.locator("flt-semantics").evaluate_all(
            """nodes => nodes.map(n => [n.getAttribute('role'), n.getAttribute('aria-label'),
               n.getAttribute('title'), n.innerText].filter(Boolean).join(' ')).filter(Boolean).slice(-35)"""))
        raise


def check(browser, base, app, version, mobile):
    width, height = (360, 780) if mobile else (1280, 860)
    profile = "phone" if mobile else "desktop"
    label = f"{app}-{profile}"
    url = f"{base}/{app}/"
    print("Loading", label, url)
    context = browser.new_context(viewport={"width": width, "height": height}, is_mobile=mobile,
                                  has_touch=mobile, device_scale_factor=1, locale="en-US")
    page = context.new_page()
    page.set_default_timeout(20000)
    failures, external = [], []
    page.on("pageerror", lambda error: failures.append(str(error)[:400]))

    def route(request):
        target = urlsplit(request.request.url)
        if target.netloc and target.netloc != urlsplit(base).netloc:
            external.append(target.netloc)
            request.abort()
        else:
            request.continue_()

    page.route("**/*", route)
    state = seed(app, version, not mobile)
    other = f"flutter.notechondria.{APPS[(APPS.index(app)+1)%3]}.local_settings"
    state[other] = json.dumps(json.dumps({"theme_mode": "L", "isolation_marker": True}))
    page.add_init_script("for (const [k,v] of Object.entries(" + json.dumps(state) +
                         ")) if (!localStorage.getItem(k)) localStorage.setItem(k, v);")
    try:
        if mobile:
            js = context.request.get(url + "main.dart.js", timeout=60000)
            if not js.ok or version.encode() not in js.body():
                raise RuntimeError(f"{label} did not serve compiled version {version}")
        page.goto(url, wait_until="domcontentloaded")
        page.wait_for_selector("flutter-view", state="attached", timeout=45000)
        page.wait_for_selector("#nc-boot", state="detached")
        # Opt in to Flutter's real accessibility tree. A canvas alone could
        # still contain a blank frame or the startup error fallback.
        placeholder = page.locator("flt-semantics-placeholder")
        if placeholder.count():
            placeholder.first.evaluate("node => node.click()")
        page.wait_for_function("""() => document.querySelector('flutter-view') !== null""")
        for _ in range(100):
            text = read_semantics(page)
            if ("Bookmarks" if mobile else "收藏") in text:
                break
            page.wait_for_timeout(200)
        page.wait_for_timeout(400)
        text = read_semantics(page)
        markers = ("Topics", "Bookmarks", "History") if mobile else ("主题", "收藏", "历史")
        if not all(word in text for word in markers):
            raise RuntimeError(f"{label} is missing library controls. Semantics: {text[:550]}")
        if "Activity" in text or "Study activity" in text:
            raise RuntimeError(f"{label} still shows activity tracking")
        if page.evaluate("key => localStorage.getItem(key)", other) != state[other]:
            raise RuntimeError(f"{label} changed another app's saved settings")
        if page.evaluate("document.documentElement.scrollWidth > innerWidth + 1"):
            raise RuntimeError(f"{label} exceeds the viewport")
        if failures or "fonts.gstatic.com" in external:
            raise RuntimeError(f"{label} startup error {failures}, external hosts {set(external)}")
        print("Verified", label, "first frame, accessible controls and isolated preferences")
        page.screenshot(path=ARTIFACTS / f"{label}.png")
        if mobile:
            exercise_library(page, label)
    except Exception:
        page.screenshot(path=ARTIFACTS / f"{label}-failure.png")
        raise
    finally:
        context.close()


def check_first_run(browser, base, app):
    """First run on a small phone with real responses from this build’s Django suite."""
    context = browser.new_context(viewport={"width": 320, "height": 568}, is_mobile=True, has_touch=True)
    page = context.new_page()
    page.set_default_timeout(12000)
    fixtures = {"handshake": "handshake", "ping": "ping", "auth/casdoor/config": "casdoor_config",
                "courses": "courses_list", "notes": "notes_page", "front-page": "front_page"}
    requests = set()

    def serve(route):
        path = urlsplit(route.request.url).path.split("/api/v1/")[-1].strip("/")
        if path not in fixtures or route.request.method != "GET":
            print("Blocked unexpected startup request", route.request.method, path)
            route.abort()
            return
        requests.add(path)
        data = json.loads((ARTIFACTS / "contract_responses" / f"{fixtures[path]}.json").read_text())
        route.fulfill(status=data["status"], json=data["body"])

    page.route("**/api/v1/**", serve)
    try:
        page.goto(f"{base}/{app}/", wait_until="domcontentloaded")
        page.wait_for_selector("flt-semantics-placeholder", state="attached", timeout=45000)
        page.locator("flt-semantics-placeholder").first.evaluate("node => node.click()")
        skip = page.get_by_role("button", name="Skip", exact=True).first
        skip.wait_for(state="attached")
        page.wait_for_timeout(350)
        page.screenshot(path=ARTIFACTS / f"{app}-tour.png")
        skip.tap()
        page.wait_for_timeout(600)
        if "courses" not in requests or "Bookmarks" not in read_semantics(page):
            raise RuntimeError(f"first-run tour did not lead to the online library: {requests}")
        print("Verified", app, "first run and dismissible tour at 320px")
    finally:
        page.screenshot(path=ARTIFACTS / f"{app}-first-run.png")
        context.close()


def check_failure(browser, base, app, version):
    """The localized, saved dark theme and reload control survive a broken loader."""
    context = browser.new_context(viewport={"width": 320, "height": 660}, color_scheme="light")
    page = context.new_page()
    state = seed(app, version, True)
    page.add_init_script("for(const [k,v] of Object.entries(" + json.dumps(state) + ")) localStorage.setItem(k,v);")
    page.route("**/flutter_bootstrap.js", lambda route: route.abort())
    page.goto(f"{base}/{app}/")
    boot = page.locator('#nc-boot.dark[data-state="failed"]')
    boot.get_by_role("button", name="重新加载").wait_for(timeout=8000)
    print("Verified", app, "localized boot failure and reload")
    context.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base")
    parser.add_argument("--apps", nargs="+", choices=APPS, default=APPS)
    args = parser.parse_args()
    ARTIFACTS.mkdir(exist_ok=True)
    version = Path("VERSION").read_text().strip()
    base = args.base
    if not base:
        server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietServer, directory="site"))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{server.server_port}/Notechondria"
    errors = []
    with sync_playwright() as driver:
        browser = driver.chromium.launch(executable_path="/usr/bin/chromium",
            args=["--disable-dev-shm-usage", "--enable-unsafe-swiftshader", "--disable-background-networking"])
        try:
            for app in args.apps:
                for mobile in (True, False):
                    try:
                        check(browser, base, app, version, mobile)
                    except Exception as error:
                        errors.append(f"{app} ({mobile=}) {error}")
                        print(errors[-1], file=sys.stderr)
                check_failure(browser, base, app, version)
                if not args.base:
                    try:
                        check_first_run(browser, base, app)
                    except Exception as error:
                        errors.append(f"{app} first run {error}")
                        print(errors[-1], file=sys.stderr)
        finally:
            browser.close()
    if errors:
        raise SystemExit("Web startup failed: Jenkins.Test/browser — " + str(len(errors)) + " checks failed")


if __name__ == "__main__":
    main()
