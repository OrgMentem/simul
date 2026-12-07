#!/bin/bash
# One level of each projects folder. Return NUL records even for paths with spaces.
while IFS= read -r -d '' folder; do
	for path in "$folder"/*; do
		if [ -d "$path" ]; then printf '%s\0' "$path"; fi
	done
done
