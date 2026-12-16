package app

import "core:strings"

// GITGUD_VERSION is set by release builds (-define:GITGUD_VERSION=1.2.3, see
// release.yml); local builds report the development version.
VERSION :: #config(GITGUD_VERSION, "0.0.1-preview")

// version_label is the version as shown in the status bar ("v1.2.3").
version_label :: proc() -> string {
	if strings.has_prefix(VERSION, "v") { return VERSION }
	return "v" + VERSION
}
