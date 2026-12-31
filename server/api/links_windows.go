package api

import "os"

func linked(os.FileInfo) bool { return false }

func likeOwner(string, os.FileInfo) error { return nil }
