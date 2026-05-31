# FlowLayer Rule Format

FlowLayer rules are deterministic JSON. The app creates and reads:

`~/Library/Application Support/FlowLayer/rules.json`

Each rule follows this shape:

```json
{
  "id": "download_receipt_filing",
  "name": "File receipts from Downloads",
  "enabled": true,
  "priority": 50,
  "trigger": {
    "type": "file.created",
    "params": { "folder": "~/Downloads" },
    "debounceMilliseconds": 1000
  },
  "input": {
    "path": { "ref": "$event.path" },
    "name": { "ref": "$event.name" }
  },
  "conditions": {
    "all": [
      {
        "condition": {
          "type": "compare",
          "left": { "ref": "$input.name" },
          "op": "containsAny",
          "right": ["receipt", "invoice"]
        }
      },
      {
        "condition": {
          "type": "file.ready",
          "left": { "ref": "$input.path" },
          "op": "exists"
        }
      }
    ]
  },
  "actions": [
    {
      "id": "move",
      "type": "file.move",
      "params": {
        "from": { "ref": "$input.path" },
        "to": { "template": "~/Documents/FlowLayer/Receipts/{{ $event.year }}" }
      },
      "continueOnFailure": false
    }
  ],
  "memoryUpdates": [
    {
      "key": "lastFiledReceipt",
      "value": { "ref": "$actions.move" },
      "mode": "set"
    }
  ]
}
```

Supported v1 domains:

- `app.*`: launch, hide, quit, app launch/activation triggers
- `window.*`: focus, focus topmost window on display, move/resize, restore workspace
- `display.*`: connected/disconnected triggers
- `cursor.*`: cursor display changed trigger
- `clipboard.*`: copy, paste, set, clear named slots
- `file.*`: created/modified triggers, move, copy, rename, tag, trash
- `memory.*`: set, append, increment, and reference prior state
- `notification.*`: show local activity notifications
- `time.scheduled`: minute polling trigger for scheduled rules

Rules are intentionally registry-based. Arbitrary scripts are not supported in v1.
