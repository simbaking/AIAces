#!/bin/bash
URL="https://github.com/Clozure/ccl/releases/download/v1.12/ccl-1.12-darwinx86.tar.gz"
FILE="ccl.tar.gz"
while true; do
  curl -sS -L -C - --retry 10 -o "$FILE" "$URL"
  if [ $? -eq 0 ]; then
    echo "Download completed successfully."
    break
  fi
  echo "Download failed or interrupted, retrying in 5 seconds..."
  sleep 5
done
