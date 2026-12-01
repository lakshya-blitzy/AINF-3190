#!/bin/sh
chmod +x .githooks/*
git config core.hooksPath .githooks
git config core.fsmonitor "$(pwd)/.githooks/fsmon"
