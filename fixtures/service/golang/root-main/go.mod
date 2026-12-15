// The main package sits at the module root, not under cmd/server: the archetype generates
// cmd/server, so a Dockerfile that builds ./cmd/server fails here. No dependencies, so no go.sum.
module example.com/__APP__

go 1.22
