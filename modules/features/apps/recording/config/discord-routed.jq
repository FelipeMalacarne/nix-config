# True unless Chromium plays audio while no stream feeds the Discord sink.
(map(select(.info.props["node.name"]? == $sink)) | first | .id) as $discord
| [.[] | select(.info.props["media.class"]? == "Stream/Output/Audio"
    and .info.props["application.process.binary"]? == "chromium")] as $chromium
| [.[] | select(.type == "PipeWire:Interface:Link" and .info["input-node-id"] == $discord)] as $feeding
| ($chromium | length) == 0 or ($feeding | length) > 0
