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
# LECTERN_HEADLESS, which -Dheadless_tests=true sets for CI's virtual display. GSETTINGS_BACKEND=memory leaves the
# user's settings alone.
ui_smoke_env = environment({
    'GSETTINGS_BACKEND': 'memory',
    'LECTERN_FIXTURE': meson.project_source_root() / 'test' / 'fixtures' / 'deck.deckcraft',
    'LECTERN_CLIP': meson.project_source_root() / 'test' / 'fixtures' / 'clip.ogv',
    'GSETTINGS_SCHEMA_DIR': meson.project_build_root() / 'data',
    # The thesaurus is chosen by the locale, and there is none for C.UTF-8
    'LANG': 'en_US.UTF-8',
    # No portal to hand things to: a link nothing can open must fail here, not wait on a chooser
    'GDK_DEBUG': 'no-portals',
})
if get_option('headless_tests')
    ui_smoke_env.set('LECTERN_HEADLESS', '1')
endif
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
    env: ui_smoke_env,
    timeout: 120,
    is_parallel: false,
)
