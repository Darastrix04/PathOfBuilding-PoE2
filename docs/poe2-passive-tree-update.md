# Updating the PoE2 passive tree to GGG export 1.0.0

This refresh is pinned to the official [Grinding Gear Games PoE2 passive-tree export](https://github.com/grindinggear/poe2-skilltree-export/tree/1.0.0), rather than the moving \`main\` branch.

## Safe update procedure

1. Work only on \`feature/ggg-passive-tree-refresh\`. Do not merge this branch into \`main\`.
2. From the repository root, run PowerShell:

   \`\`\`powershell
   powershell -ExecutionPolicy Bypass -File .\tools\Update-PoE2PassiveTree.ps1
   \`\`\`

   This downloads the pinned GGG archive, validates its tree structure and required atlas metadata, then stages \`src\TreeData\data.json\` and \`src\TreeData\assets\`. It does not touch an installed copy of Path of Building.

3. Launch the Path of Building executable from this source checkout, not your normal installed copy.
4. Open the Export/Data screen, click **Scripts >>**, and double-click **passivetree_ggg**.
5. Wait for the script to report **Done**. It writes the generated data to \`src\TreeData\1_0\tree.lua\`, copies the required WebP atlases (including the connector atlas) into \`src\TreeData\1_0\`, and only then adds version \`1_0\` to \`src\GameVersions.lua\`.
6. Close and restart the source checkout. The tree version selector should now offer **1.0.0**.

## Validation before committing

- Open a new build and verify all available classes and ascendancies appear.
- Allocate normal, notable, keystone, and ascendancy passives; confirm node artwork and curved connectors render.
- Check node tooltips/stats and jewel sockets.
- Open an older 0.5 build and confirm it still loads with its original tree version.
- Confirm the 1.0.0 tree loads after a full application restart.

Only after those checks pass, commit \`src\TreeData/1_0\` and \`src/GameVersions.lua\` to this feature branch. The downloaded root \`src\TreeData/data.json\` and \`src\TreeData/assets\` are converter inputs; they do not need to be committed.

## Converter compatibility note

GGG's 1.0.0 export also consolidates connector artwork into the `line.webp` atlas; the converter adds the `line.json` frames and aliases them to PoB's three connector namespaces. It no longer relies on the old per-connector PNG files.

GGG's 1.0.0 export no longer provides the old \`node.edges\` / \`data.edges\` arrays. Curved-edge metadata is now supplied sparsely in each node's \`connections\` array, while \`node.out\` remains the complete adjacency list. The converter now maps this metadata by target node and treats links without explicit arc metadata as straight connectors. It also preserves the GGG node string IDs, recipe data, blighted/multiple-choice flags, and additional passive/variant metadata that the current tree model does not yet actively calculate. A legacy edge-array fallback remains for older exports.
