# Architecture

`Sources/StenoCore` is a Swift package target with no UI dependencies. The existing universal app build compiles the same source files. Carbon key codes, HID transport, Javelin tape, Plover log polling, typed outline input and translated text remain adapter concerns.

The core represents standard steno as ordered physical key bits. Left and right key identities are distinct. An outline is a nonempty stroke sequence. Text spelling can preserve writer conventions at the adapter while canonical comparison uses key masks. Validation, result, assistance and timing quality are independent of each other.

At baseline the overlay owns `DrillRun`, accepts one answer at a time, resets uptime on focus and stores word aggregates in UserDefaults. Both-hands, finger and vowel drills do not update those aggregates. The event contract provides a route for all drills to emit original evidence.
