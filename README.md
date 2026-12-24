# RestedRoster

Rested XP for every character on your account, on World of Warcraft: Forever, without logging in to each
one.

The XP bar only shows rested XP up to the end of the current level, and only for the character you are on.
RestedRoster saves each character's rested pool when it logs out, then estimates how much it has gained
since. It shows the result in levels, so a pool larger than one level is visible too.

## Use

`/rested`, or RestedRoster in the minimap's addon menu, opens the roster window: one bar per character,
best rested first. The bar holds the full 1.5 levels of rested XP, and the line on it marks one level. It
turns green once the pool is full. A paler bar is an estimate, and your current character is highlighted.
Drag the window by its title. Escape closes it.

The roster also prints in chat a few seconds after each login (`/rested quiet` turns that off and on).
`/rested chat` prints it again:

```
RestedRoster: rested XP (cap 1.5 levels)
  Name 34  ~1.50 lvl (100%)  full  rested area, 3d ago
  Name 22  0.41 lvl (27%)  full in 8d 2h  rested area, you
  Name 17  ~0.12 lvl (8%)  full in 42d  outside, 2d 5h ago
  Name 60  no XP to gain
```

- `~` marks an estimate. The character you are on is read from the client.
- "outside" means the character logged out away from an inn or city, where rested XP builds a quarter as
  fast.
- `/rested forget <name>` removes a character you deleted.

A character shows up after it has logged in once with the addon enabled.

## How the estimate works

It starts from the Classic rule: 5% of the level's XP every 8 hours in an inn or city, a quarter of that
outside, up to 1.5 levels. Forever may use other numbers. Each time you log in on a character, the addon
compares its estimate with the client's real value. If they differ by 5% of a level or more it says so in
chat, and from then on it uses the median rate it measured on your account instead of the Classic rule.
Logins after less than an hour away, after a level change, or with a full pool teach it nothing.

Rested XP in instances and encounters can come back as a secret value. The addon then keeps the last record
and does not write a zero.

## Licence

MIT.
