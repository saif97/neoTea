# The core and the interface are separate

`lua/neotea/` talks to T3 and never draws. `lua/neotea_ui/` draws and never names a T3 field or command. It requires only `neotea.api` and `neotea.config` from the core. T3's contract is private and changes between releases, so a change there must stop at the core. It also lets the interface be tested against a fake API. `tests/core_boundaries.lua` enforces the split.
