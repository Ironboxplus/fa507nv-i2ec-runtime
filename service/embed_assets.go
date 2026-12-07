package main

import _ "embed"

// Embedded official signed LpcIO.bin (replaced from namazso/PawnIO.Modules 0.2.12 in CI release build).
//
//go:embed assets/LpcIO.bin
var embeddedLpcIO []byte
