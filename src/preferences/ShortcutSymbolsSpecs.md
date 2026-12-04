# Shortcut symbols

ShortcutRecorder must parse each modifier glyph into its own modifier flag, including
modifier-only hold shortcuts. Special-key glyphs must retain their distinct key codes.
These contracts apply to both Intel and Apple silicon builds; a test run on one
architecture does not verify the other.

`ShortcutSymbolsTests` exercises the linked library with Swift string inputs. The Xcode 27.1
Intel linker corrupted the library's Objective-C UTF-16 literals after relocatable linking, so
the hold shortcut parsed with no modifier flags and the bare keys were registered as global
shortcuts (#6138).
