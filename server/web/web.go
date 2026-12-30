// Package web holds the finished web client inside the program.
package web

import (
	"embed"
	"io/fs"
)

//go:embed all:dist
var dist embed.FS

func Files() fs.FS { f, _ := fs.Sub(dist, "dist"); return f }
