package entities

import (
	"cmp"
	"encoding/json"
	"errors"
	"maps"
	"slices"
	"strings"
)

// The npm packages that run beside a deployment's key are locked here: the
// `wrangler` that publishes to Cloudflare, and every package below it. No line
// of the manifest names them, so the lock file itself is read.
const (
	LockedPath    = "global/scripts/deploy/cloudflare/wrangler/package-lock.json"
	LockedPackage = "wrangler"
)

const (
	lockedFolder    = "node_modules/"
	lockedRegistry  = "https://registry.npmjs.org/"
	lockedAlgorithm = "sha512-"
)

// NpmLock is what a package-lock.json installs.
type NpmLock struct {
	// Version is the release of the package the lock exists for.
	Version string
	// Packages are all packages it installs, each once, in name order.
	Packages []AdvisoryQuery
}

// ParseNpmLock reads a package-lock.json. A file that does not name `name` is
// an error: an empty answer would read as "no known vulnerabilities". So is a
// package that does not come from the registry, or has no checksum: no advisory
// is filed under it, and nothing holds its bytes.
func ParseNpmLock(text, name string) (NpmLock, error) {
	var file struct {
		Packages map[string]struct {
			// Name is there when the folder has another name than the package.
			Name      string `json:"name"`
			Version   string `json:"version"`
			Resolved  string `json:"resolved"`
			Integrity string `json:"integrity"`
		} `json:"packages"`
	}
	if err := json.Unmarshal([]byte(text), &file); err != nil {
		return NpmLock{}, err
	}
	lock := NpmLock{Version: file.Packages[lockedFolder+name].Version}
	if lock.Version == "" {
		return NpmLock{}, errors.New("the lock file names no version of " + name)
	}
	seen := make(map[AdvisoryQuery]struct{}, len(file.Packages))
	for folder, locked := range file.Packages {
		_, own, found := strings.CutLast(folder, lockedFolder)
		if !found {
			// The project itself.
			continue
		}
		if !strings.HasPrefix(locked.Resolved, lockedRegistry) ||
			!strings.HasPrefix(locked.Integrity, lockedAlgorithm) {
			return NpmLock{}, errors.New("the lock file takes " + folder +
				" from outside the npm registry, or without its SHA-512 checksum")
		}
		pkg := Package{Ecosystem: EcosystemNpm, Name: cmp.Or(locked.Name, own)}
		seen[AdvisoryQuery{Package: pkg, Version: locked.Version}] = struct{}{}
	}
	lock.Packages = slices.SortedFunc(maps.Keys(seen), func(a, b AdvisoryQuery) int {
		return cmp.Or(cmp.Compare(a.Package.Name, b.Package.Name), cmp.Compare(a.Version, b.Version))
	})
	return lock, nil
}
