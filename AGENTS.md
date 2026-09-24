# Project skills

For the grid-overlay companion — making a cursor-tracking face character from an image (clay/3D style), its assets, gaze motion, the web test page, the app player (`CharacterCompanion`) and the character menu — read and use [.agents/skills/clay-gaze-character/SKILL.md](.agents/skills/clay-gaze-character/SKILL.md).

The accepted behaviour: a floating head only (no body), eyes dart then hold and always point toward the cursor, head poses swap without crossfade while blinking, and per-pose eye geometry comes from the model-drawn eyed references. Verify with real mouse input and captured frames before reporting.

For Aseprite pixel-character drawing, read [.agents/skills/aseprite-pixel-character/SKILL.md](.agents/skills/aseprite-pixel-character/SKILL.md). That skill describes the earlier pixel cat, which has been removed from the app; its runtime paths (`CatCompanion`, `Resources/CatMotion`) no longer exist.

Keep artwork work scoped to the requested assets. Wiring sprites into the app is a separate task unless requested. Preserve existing worktree changes.
