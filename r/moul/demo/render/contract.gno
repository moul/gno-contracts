package render

import (
	"chain/runtime/unsafe"
	"strings"

	"gno.land/p/moul/kit/ui/v0"
	reg "gno.land/r/moul/releases/v0"
)

// self is this version's own package path, computed once at init, which is
// the one moment the current realm is this one for certain. It is how this
// version asks gno.land/r/moul/releases/v0 whether it is still the latest.
var self = unsafe.CurrentRealm().PkgPath()

func Hello() string {
	return "Hello World!"
}

func greetings(name string) string { // private
	return "Welcome, " + ui.Inline(name) + "!"
}

// Render prepends the registry's banner, "" while this is the latest version
// of the "render" project and a notice pointing at the newer one afterwards.
// This realm has no write path, so the banner is the whole integration; a
// realm with writes adds reg.AssertWritable("render", self) to each of them.
func Render(path string) string {
	return reg.Banner("render", self) + route(path)
}

func route(path string) string {
	switch {
	case path == "hello":
		return Hello()
	case strings.HasPrefix(path, "greetings/"):
		name := strings.Split(path, "/")[1] // take string after slash
		name = strings.Title(name)          // capitalize first letter
		return greetings(name)
	case path == "":
		out := "- [hello](/r/moul_basics_004:hello)\n"
		out += "- [greetings/Manfred](/r/moul_basics_004:greetings/Manfred)\n"
		return out
	}
	return "404"
}
