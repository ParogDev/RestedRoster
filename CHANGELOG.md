# Changelog

## 0.1.2

- Fixed: characters were saved under their first name, so characters sharing one overwrote each other and
  the roster only ever held the last one played. Records are now kept per character and show the full
  name. Records from 0.1.0 and 0.1.1 are dropped; each character comes back at its next login.

## 0.1.1

- Fixed: at logout the client answers 0 XP out of 0, and the addon saved that, so every character you left
  showed "no XP to gain". It now keeps the last values read during the session and stamps the logout time.
- The roster prints by itself a few seconds after each login. `/rested quiet` turns that off and on.

## 0.1.0

- First version: `/rested` lists every character's rested XP in levels, estimated for the ones you are not
  on, with the time until the pool is full.
- Each login checks the estimate against the real value and learns the rate this client uses.
