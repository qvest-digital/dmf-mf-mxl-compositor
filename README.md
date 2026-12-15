# dmf-mf-mxl-compositor

MXL mosaic compositor, packaged as a DMF media function image. Reads MXL video
flows zero-copy through libmxl, composites them into a single mosaic, encodes
that once, and publishes it over RTSP.

Image: `ghcr.io/qvest-digital/dmf-mf-mxl-compositor`

The chart that deploys this image lives in
[`dmf-catalog`](https://github.com/qvest-digital/dmf-catalog), next to the
`MediaFunctionClass` that points at it. This repository builds the image and
nothing else.

## mxl-multi-compositor

One dedicated reader thread per flow reads one grain per period of
`MXL_GRAIN_RATE` from the MXL ring buffer. A flow no faster than that rate is
shown grain by grain, its grains repeated where it is slower; a faster one is
sampled at the head, so its grains drop evenly. A GStreamer `compositor`
element lays the raw frames out at their native tile size and hands the
composed frame, scaled once where `MXL_OUTPUT_WIDTH` and `MXL_OUTPUT_HEIGHT`
name a size, to a single x264 encoder at `MXL_GRAIN_RATE`, with a 2 s GOP,
so there is no per-flow decode pass. The encoded bitstream goes to
`rtspclientsink`. An RTSP server that is not up yet, or one that goes away
under a running mosaic, fails the output and nothing else: the pipeline is
stopped and played again after 1 s, doubling to at most 30 s while it keeps
failing and back to 1 s once the output ran for a minute, while the readers
keep reading. Any other pipeline error exits.

| Variable | Default | Meaning |
|---|---|---|
| `MXL_FLOW_IDS` | none, required | Space-separated flow UUIDs, one per tile |
| `MXL_DOMAIN` | `/domain` | MXL domain directory to read from |
| `MXL_DOMAINS_DIR` | `domains` beside `MXL_DOMAIN` | Directory of further domains, one per id, a tile can be connected in |
| `MXL_COMPOSITE_OUT` | `rtsp://mediamtx:8554/composite` | RTSP publish target |
| `MXL_FRAME_WIDTH` | `1920` | Tile width, must match the flow definition |
| `MXL_FRAME_HEIGHT` | `1080` | Tile height, must match the flow definition |
| `MXL_GRAIN_RATE` | `50/1` | Rate of every tile, the output and the NMOS caps; `numerator/denominator` or whole |
| `MXL_GRID_COLS` | derived | Column count override |
| `MXL_OUTPUT_WIDTH` | canvas width | Encoded width; set with `MXL_OUTPUT_HEIGHT` or not at all |
| `MXL_OUTPUT_HEIGHT` | canvas height | Encoded height; set with `MXL_OUTPUT_WIDTH` or not at all |
| `COMPOSITOR_MAX_BITRATE_KBPS` | none | Upper bound on the encoder bitrate |
| `MXL_STATS_PORT` | `9090` | Port for `/stats.json` and `/metrics` |
| `MXL_TILES` | flow count | Tile count; tiles beyond `MXL_FLOW_IDS` start empty |

No tiles -- neither `MXL_FLOW_IDS` nor `MXL_TILES` -- exits non-zero, as does
an `MXL_GRAIN_RATE` that is not two positive integers, or an output size that
is only half set or not two positive even integers. Opening a reader retries
indefinitely rather than exiting, once a second, so a flow that is not yet
present does not turn into a crash loop.

Grid geometry is computed once the flow count is known: `cols = ceil(sqrt(n))`,
`rows = ceil(n / cols)`. The canvas is `cols * MXL_FRAME_WIDTH` by
`rows * MXL_FRAME_HEIGHT`; tiles are composited at their native size. With an
output size set, the composed canvas is scaled to it once before encoding, and
a size of another aspect ratio is letterboxed in black rather than stretched.
The encoder bitrate is 6000 kbps per 1280x720 of encoded area, at least 6000,
and at most `COMPOSITOR_MAX_BITRATE_KBPS` where that is set.

`GET /stats.json` on `MXL_STATS_PORT` returns per-flow `fps`, `pushed`,
`missed`, `mbps` and `live`, plus `cols`, `rows`, `outW`, `outH` (the
encoded size), `grainBytes`, `outputUp` (the pipeline plays, so the RTSP
output has its server) and `outputRetries` (how often the output failed). A
frame counts as pushed once the pipeline took it, so a tile reads `0` fps
while the output is down. It is CORS-open.

`GET /metrics` on the same port returns every tile's counts as Prometheus
text, from [libmxl-monitoring](https://github.com/marquies/libmxl-monitoring):
`mxl_reader_*` series labelled `flow="tile-0"`, `flow="tile-1"` and so on,
whichever flow the tile shows. They hold whether the tile's domain and flow
could be reached, and the outcome of the grain each tick reads in order:
read, too early, too late, missing, invalid or incomplete. Grains a tile jumps
over to catch up with its flow count as skipped, unless the flow is faster
than `MXL_GRAIN_RATE` and sampled by design. A flow with no writer counts as
not found. A flow the tile refuses counts as wrong format, or as wrong
resolution where only its frame size differs. A tile with nothing connected
is in state `disconnected`.

## NMOS

With `NMOS_HOST_ADDRESS` set the compositor is an NMOS Node: it registers over
AMWA IS-04 and offers one BCP-007-03 MXL Receiver per tile over IS-05, named
`tile-0`, `tile-1`, and so on. A controller connecting a Receiver to an MXL
Sender puts that flow on the tile; disconnecting it, or connecting it with no
flow, leaves the tile black. A tile started from `MXL_FLOW_IDS` is reported as
already connected to that flow.

The Receivers are served under IS-05 v1.2, the first version that knows the
MXL transport. Each lists every domain it can read in its `mxl_domain_id`
constraint and refuses any other: the domain `MXL_DOMAIN` names, then each
directory under `MXL_DOMAINS_DIR` named by a domain id whose `domain_def.json`
carries that id, as BCP-007-03 lays the file out. A tile reads the connected
flow in the domain it was connected in. The list is read when the Node starts,
so a domain created later is connectable after a restart. The Node is not
started until at least one domain yields a UUID: an MXL Receiver with no domain
to name is one no controller can route to. It retries every ten seconds and
logs why; the mosaic runs meanwhile.

Each Receiver's BCP-004-01 caps name v210 at `MXL_FRAME_WIDTH` by
`MXL_FRAME_HEIGHT`, progressive, at `MXL_GRAIN_RATE`, so a controller offers
it only flows of that format and rate. A flow whose frame size is not the
tile's is not shown, because tiles are composited at their native size without
scaling; the tile stays black and the reason is logged. A flow of another rate
is shown at the tile's.

### Monitors

With `NMOS_CONTROL_PORT` set the Node serves the IS-12 Control Protocol there,
with an AMWA BCP-008-01 `NcReceiverMonitor` per Receiver in a
`receiver-monitors` block, linked to its Receiver by a touchpoint. Once a
second each tile showing a flow gives its monitor the statuses its
`/metrics` counts since the second before decide, as libmxl-monitoring judges
them: the link from the MXL domain being available, the connection from the
flow being open and read without stalls, losses, failed or late reads, no
external synchronization, and the stream from the content read and from a
flow refused for its format or size. A tile moving to another flow is judged
once it reads the new one. `GetLostPacketCounters` answers the grains skipped
and missing, `GetLatePacketCounters` the reads too early past the grace, both
since the last reset. nmos-cpp applies the reporting delay, counts
transitions, derives the overall status, and has a monitor inactive while its
Receiver is.

The port must differ from `NMOS_HTTP_PORT` and `MXL_STATS_PORT`; one that is
not a port, or is one of those, exits non-zero.

### Connections across a restart

IS-05 keeps a Receiver's connection in memory. With
`NMOS_CONNECTIONS_CONFIGMAP` naming a ConfigMap in the pod's namespace, the
compositor stores each tile's connection there, one key per Receiver name, as
the `sender_id`, `master_enable` and `transport_params` of its `/active`. A
controller's activation replaces the stored value and a disconnect removes it.
Writes happen off the activation path and are retried until the API server
takes them.

At startup the Node replays each stored connection against its own
Connection API as an immediate `/staged` activation, so `/active` and the IS-04
subscription name the same Sender as before and the tile reopens the flow. A
stored connection takes the tile over `MXL_FLOW_IDS`; a disconnect removes it, so
a tile `MXL_FLOW_IDS` names shows that flow again after the next start. A flow that no longer
exists is connected anyway and the tile stays black until it appears; a domain
the Node no longer reads is refused by IS-05, logged, and the tile starts as
configured. A ConfigMap that cannot be read within ten seconds, or that
answers with a client error such as 403 or 404, is given up on for that start:
the tiles start as configured and later activations are still stored.

The ConfigMap must exist. The pod's service account needs `get` and `patch`
on it; the API server, namespace, token and CA are the ones every pod is given
(`KUBERNETES_SERVICE_HOST`, `KUBERNETES_SERVICE_PORT` and
`/var/run/secrets/kubernetes.io/serviceaccount`).

| Variable | Default | Meaning |
|---|---|---|
| `NMOS_HOST_ADDRESS` | unset, NMOS off | Address the Node APIs are reached at |
| `NMOS_HOST_NAME` | the pod's DNS name | DNS name the Node APIs are reached at; required with NMOS outside Kubernetes |
| `NMOS_POD_NAMESPACE` | none | Namespace of the pod, which names its DNS record; required with NMOS where `NMOS_HOST_NAME` is unset |
| `NMOS_SEED` | none, required with NMOS | Seed for resource ids; stable per instance |
| `NMOS_HTTP_PORT` | library default | Port for the Node and Connection APIs |
| `NMOS_CONTROL_PORT` | unset, no IS-12 | Port of the IS-12 Control Protocol, with a BCP-008-01 monitor per Receiver |
| `NMOS_LABEL` | `MXL compositor` | Node and Device label |
| `NMOS_DESCRIPTION` | `MXL mosaic compositor` | Node and Device description |
| `NMOS_REGISTRY_HOST` | unset, DNS-SD | Fixed IS-04 Registration API; disables discovery |
| `NMOS_REGISTRY_PORT` | `80` | Its port |
| `NMOS_SYSTEM_HOST` | `NMOS_REGISTRY_HOST` | Fixed IS-09 System API |
| `NMOS_SYSTEM_PORT` | `NMOS_REGISTRY_PORT` | Its port |
| `NMOS_DNS_DOMAIN` | the host name's domain, else the library default | DNS-SD domain to browse for a registry |
| `NMOS_CONNECTIONS_CONFIGMAP` | unset, not kept | ConfigMap that keeps tile connections across restarts |

The Node advertises its APIs under its host name, then under
`NMOS_HOST_ADDRESS`, so the host name has to be a DNS name that resolves to
it. `NMOS_HOST_NAME` sets it; it must contain a dot and must not be an
address. Unset, it is the pod's DNS name,
`<address with dashes>.<namespace>.pod.<cluster domain>`, which CoreDNS
serves with `pods insecure` or `pods verified`. The cluster domain is taken
from the `<namespace>.svc.` entry in the last search line of
`/etc/resolv.conf`. The compositor exits where neither yields a name.

The Node is [NvNmos](https://github.com/NVIDIA/nvnmos), NVIDIA's C API over
nmos-cpp, pinned by commit in the Dockerfile's `NVNMOS_REF`.

### Conformance

    tests/nmos/run.sh

stands up an nmos-cpp registry, an MXL test pattern writer and the compositor
as a Node with Docker Compose, checks that `/metrics` counts the reads of a
tile connected to the written flow and reports idle tiles as disconnected,
checks over IS-12 that the tile's monitor is healthy, an idle tile's inactive
and one connected to a missing flow unhealthy, checks that a connection is
stored and restored across a restart of the
compositor against a stand-in for the Kubernetes API that serves the one
ConfigMap, and runs the AMWA NMOS Testing Tool's IS-04-01, IS-05-01, IS-05-02
and BCP-007-03-01 suites against it. A warning is reported but does not fail a
suite. It needs `/dev/shm` for the MXL domain, and curl, jq and openssl.

## Building

    docker build -t dmf-mf-mxl-compositor .

`ARG GO_MXL_TAG` selects the `go-mxl-builder` and `go-mxl-runtime` base images.
`ARG NVNMOS_REF` and `ARG NVNMOS_BUILD`, a hash over `docker/nvnmos/`, select
the libnvnmos image, built from `docker/nvnmos/Dockerfile`:

    docker build -f docker/nvnmos/Dockerfile --build-arg NVNMOS_REF=<ref> \
        -t ghcr.io/qvest-digital/dmf-mf-mxl-compositor/nvnmos:<ref>-<build> docker/nvnmos

Its dependencies are compiled from source and take the better part of an hour,
so the build workflow publishes it only when the pinned tag is missing, and the
compositor image copies the library and its SBOM fragment out of it.

### go-mxl lock-step

MXL's domain protocol requires every reader and writer sharing a domain to load
a byte-identical `libmxl.so`. A mismatch with any other process on the same
domain surfaces as `MXL_ERR_UNKNOWN` from `mxlCreateFlowReader`, or as grains
that are present but read as garbage.

A `GO_MXL_TAG` bump that changes the `libmxl.so` of the base image is therefore
safe only together with the same change in every other image reading or writing
that domain. go-mxl releases do not always change the library, so Renovate's
bumps against the inline marker above the `ARG` line are checked by comparing
`/opt/libmxl/lib/libmxl.so*` of the old and new runtime image.

The MXL headers and `libmxl.so` come from the base image: the builder
installs them under `/opt/libmxl`, and `-DMXL_INCLUDE_DIR=` points the build
elsewhere.

## Releasing

release-please runs in manifest mode with one package for the repository,
producing a `1.0.0-rc.N` prerelease series tagged `vX.Y.Z`. Publishing a
release triggers the image build, which tags the image with the version minus
the leading `v`. Every push to `main` also publishes a short-sha tag and
`latest`.

## License

The sources in this repository are licensed under the
[Apache License 2.0](LICENSE).

The image encodes with GStreamer's `x264enc` from `gstreamer1.0-plugins-ugly`,
which loads [x264](https://www.videolan.org/developers/x264.html) (`libx264`).
x264 is licensed under the
[GNU GPL, version 2 or later](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html).
The image installs it from the Debian trixie package `x264`, whose source can
be downloaded from [Debian](https://packages.debian.org/source/trixie/x264)
and from the [x264 project](https://code.videolan.org/videolan/x264). In the
image, its copyright notice is `/usr/share/doc/libx264-164/copyright` and the
GPL text is `/usr/share/common-licenses/GPL-2`.
