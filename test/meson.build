# The async engine facade against the real engine. Needs no display.
session_test = executable(
    'test-session',
    'SessionTest.vala',
    app_sources,
    config_file,
    dependencies: app_deps,
    vala_args: craft_vala_args,
    build_by_default: false,
)
test(
    'session',
    session_test,
    env: ['LECTERN_FIXTURE=' + meson.project_source_root() / 'test' / 'fixtures' / 'deck.deckcraft'],
    timeout: 120,
)

# Drives the real window; run through tools/test-headless.sh, never on the live desktop. Exits 77 (skipped) without
# LECTERN_HEADLESS. GSETTINGS_BACKEND=memory leaves the user's settings alone.
ui_smoke_test = executable(
    'test-ui-smoke',
    app_sources,
    'UiSmoke.vala',
    config_file,
    dependencies: app_deps,
    vala_args: craft_vala_args,
    build_by_default: false,
)
test(
    'ui-smoke',
    ui_smoke_test,
    env: [
        'GSETTINGS_BACKEND=memory',
        'LECTERN_FIXTURE=' + meson.project_source_root() / 'test' / 'fixtures' / 'deck.deckcraft',
        'GSETTINGS_SCHEMA_DIR=' + meson.project_build_root() / 'data',
    ],
    timeout: 120,
    is_parallel: false,
)
