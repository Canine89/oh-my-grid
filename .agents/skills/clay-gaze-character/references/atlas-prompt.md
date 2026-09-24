# Atlas prompt

Use with the built-in image-generation tool after inspecting the character identity image and `assets/pose-guide/sheet.png`. Replace the identity details; do not inherit the reference character's leaning pose.

> Create a production 3×3 atlas of the SAME floating clay head. Image 1 is character identity only: [hair, colors, material, accessories and facial marks]. Image 2 is the mandatory head-angle chart, supplying only geometric orientation, not its human anatomy or drawing style.
>
> Nine equal cells, clear transparent gutters, genuine alpha, complete heads, identical scale and lighting. Row order: up-left/up/up-right; left/front/right; down-left/down/down-right. Real yaw about 30° and pitch about 22°, no sideways roll or rotated 2D cutouts. Front is upright with a level eye line. Up: raised chin, less crown. Down: tucked chin, more crown. Vertical views remain straight.
>
> Eye line: up-left has the near RIGHT eye HIGHER than the far LEFT eye; up-right has the near LEFT eye HIGHER than the far RIGHT eye. In both down diagonals the near eye is LOWER. The far eye narrows and spacing foreshortens naturally. All facial marks and glasses rotate with that same face plane. Both black oval button eyes are OPEN, below the bangs, fully on skin. Keep visible skin clearance between eyes and glasses frames/hair. No white eyeballs or extra facial features.
>
> Only hair, face, ears and existing accessories, ending at the chin. No neck, body, clothing, props, floor, shadows, labels, borders or checkerboard. Preserve the character's identity across all nine cells; do not mirror asymmetrical accessories.

For a failed cell, use its drawing as the identity target and a verified corresponding pose as the geometry reference. Request ONE isolated replacement head, state the incorrect eye-height relationship and the required opposite relationship explicitly, and preserve all untargeted features. Reslice only when needed; apply approved cell overrides afterward. A prompt's requested angle is not evidence that the generated image obeys it.
