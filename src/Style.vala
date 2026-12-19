/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Lectern.Style {
    /** The header bar colour: same pair as the AppStream branding, so the store and the app match. */
    public OculusCraft.Brand brand () {
        return new OculusCraft.Brand ("#cf4033", "#8f2a22");
    }

    /** Loads the app's CSS (the shared rules come from liboculuscraft). Call once the display exists. */
    public void load () {
        OculusCraft.Style.load ("lectern", """
            .lectern-canvas {
                background-color: alpha(currentColor, 0.06);
            }

            /* The colour the selected shape has now. */
            button.lectern-chosen {
                box-shadow: 0 0 0 2px var(--accent-color, @accent_color);
            }

            /* The selected slide in the sorter: accent tint plus an accent bar, in light and dark. */
            .navigation-sidebar row:selected {
                background-color: alpha(var(--accent-color, @accent_color), 0.22);
                box-shadow: inset 4px 0 0 var(--accent-color, @accent_color);
            }

            .navigation-sidebar row:selected .lectern-slide {
                box-shadow: 0 0 0 2px var(--accent-color, @accent_color);
            }

            /* A cell of the Insert > Table grid. */
            button.lectern-table-cell {
                min-width: 16px;
                min-height: 16px;
                padding: 0;
                border-radius: 2px;
                box-shadow: inset 0 0 0 1px alpha(currentColor, 0.35);
            }

            button.lectern-table-cell.marked {
                background-color: alpha(var(--accent-color, @accent_color), 0.5);
            }

            /* The chosen decorative text style. */
            button.lectern-style:checked {
                box-shadow: 0 0 0 2px var(--accent-color, @accent_color);
            }

            .lectern-slide {
                box-shadow: 0 0 0 1px alpha(black, 0.10),
                            0 1px 3px alpha(black, 0.16),
                            0 6px 18px alpha(black, 0.16);
            }

            /* Keyboard focus on the slide is visible, as it is on any other control. */
            .lectern-canvas:focus-visible {
                outline: 2px solid var(--accent-color, @accent_color);
                outline-offset: -2px;
            }
        """, brand ());
    }
}
