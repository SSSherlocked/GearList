# GearList

A World of Warcraft addon for the Forever client (interface 16001). It docks a panel
beside the character window and the inspect window, showing gear and talents at a glance.

## Features

- **Equipment tab**: one row per slot with icon, item name in quality colour, and item level.
  Hover a row for the item tooltip; shift-click to link the item in chat.
- **Talents tab**: the three talent trees side by side as an icon grid, with points per tree.
  Spent talents show their rank (gold when maxed, green otherwise); unspent ones are greyed out.
  Hover an icon for the talent tooltip.
- **Works on inspect**: the same panel appears when you inspect another player, with their
  name in class colour.
- **Movable**: drag a panel to reposition it. The character and inspect panels each remember
  their own position. `/gearlist` resets both.
- **Closable**: the small `x` in a panel's top right corner hides it. It comes back the
  next time you open the character or inspect window.
- **Lightweight**: talents are read only when they change and are cached per player.

## Install

Copy this folder into `World of Warcraft/_forever_/Interface/AddOns/` and keep the folder
name `GearList`. Then `/reload`.

No dependencies and no build step. All the code is in `GearList.lua`.

## License

MIT, see [LICENSE](LICENSE).
