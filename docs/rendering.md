# Rendering and the GPU

Slides are drawn in two stages. DeckCraft rasterises a slide on the CPU (vello_cpu, multithreaded) into a texture.
GTK then composites everything else on the GPU through GSK (Vulkan, GL or Cairo, chosen by GTK): zoom, thumbnails,
selection handles, ink, transitions and slide-show frames are render nodes on cached textures, so changing the zoom,
scrolling or running a transition never re-rasterises a slide.

## GPU rasterisation spike (decision: not adopted)

Question: should slides be rasterised with Vello on wgpu into a shared DMA-BUF instead of on the CPU?

Measured with `LECTERN_BENCH=1 cargo test --release --lib bench_show -- --nocapture` (24-core desktop, show frames
through `lc_show_render`, mean of 20):

| Slide | 1080p | 4K |
|---|---|---|
| Light (title and chart) | 1.3 ms | 3.2 ms |
| Busy (chart, diagram, 40 text boxes) | 3.8 ms | 7.4 ms |

A show frame is needed only when something on the slide changes (an animation step or a transition's final frame);
transitions between slides use two cached textures and GSK. Even if a laptop with a quarter of the cores is four times
slower, a busy 4K frame stays near 30 ms, and typical 1080p frames stay well inside a 60 fps budget.

GPU rasterisation would add wgpu and its driver variance to the Flatpak, a second code path to keep identical to the
CPU one for export and printing, and a DMA-BUF hand-off through the C ABI, for no change anyone would see. Revisit if
a real deck shows animation frames missing 60 fps on target hardware; the CPU path stays as the fallback either way.
