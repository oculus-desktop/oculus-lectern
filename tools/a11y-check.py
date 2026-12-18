#!/usr/bin/env python3
"""Reads Lectern's accessibility tree over AT-SPI, as a screen reader does, and checks that the
grid is named and that every control has a name. Run by a11y-check.sh."""
import sys
import time

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi  # noqa: E402

CONTROLS = {
    Atspi.Role.PUSH_BUTTON, Atspi.Role.TOGGLE_BUTTON, Atspi.Role.COMBO_BOX, Atspi.Role.CHECK_BOX,
    Atspi.Role.RADIO_BUTTON, Atspi.Role.SPIN_BUTTON, Atspi.Role.ENTRY, Atspi.Role.MENU_ITEM,
    Atspi.Role.SWITCH, Atspi.Role.SLIDER,
}


def walk(node, depth=0):
    yield node, depth
    try:
        count = node.get_child_count()
    except Exception:
        return
    for i in range(count):
        try:
            child = node.get_child_at_index(i)
        except Exception:
            continue
        if child is not None:
            yield from walk(child, depth + 1)


def find_app():
    desktop = Atspi.get_desktop(0)
    for _ in range(60):
        for i in range(desktop.get_child_count()):
            app = desktop.get_child_at_index(i)
            if app is not None and "lectern" in (app.get_name() or "").lower():
                return app
        time.sleep(0.5)
    return None


def main():
    app = find_app()
    if app is None:
        print("FAIL: Lectern is not on the accessibility bus")
        return 1
    time.sleep(2)
    problems = []
    names = set()
    controls = 0
    for node, depth in walk(app):
        role = node.get_role()
        name = (node.get_name() or "").strip()
        names.add(name)
        if role in CONTROLS:
            controls += 1
            if not name and not (node.get_description() or "").strip():
                problems.append(f"unnamed {role.value_nick} at depth {depth}")
    if "--dump" in sys.argv:
        for node, depth in walk(app):
            try:
                ifaces = ",".join(node.get_interfaces())
            except Exception:
                ifaces = "?"
            print("  " * depth + f"{node.get_role().value_nick} {node.get_name()!r} [{ifaces}]")
    print(f"controls inspected: {controls}")
    if "Slides" not in names:
        problems.append("the slide list has no accessible name")
    for p in problems:
        print("PROBLEM:", p)
    print("a11y check:", "FAILED" if problems else "ok")
    return 1 if problems else 0


sys.exit(main())
