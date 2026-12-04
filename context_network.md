# S926 STB Network Transport Context

## Hardware
- AZ America S926 STB, IP 192.168.1.51, UDP 20001 (loader receive port).
- Host `enp70s0` = 192.168.1.1/24; sender binds UDP 20002 and pins to the NIC.
- Paint hook `0x8051F770` -> cave `0x80A67724`. App base `0x802B0000`.
- Task create `0x8046BA38`; thread stack 16 KB; `synci` needs mips32r2.

## Socket ABI (corrected 2026-12-02, verified from vendor call sites)
The raw entries were swapped in earlier notes.  The vendor's own calls at
`0x806A0350` (XOR-obfuscated 10-byte discovery packet) and `0x80738010` settle
it:

| call | address | 6th argument |
|---|---|---|
| `sendto(fd,buf,len,flags,to,tolen)` | `0x80772BD0` | `tolen` by **value** |
| `recvfrom(fd,buf,len,flags,from,&fromlen)` | `0x80772D50` | **pointer**; the callee does `lw $5,0(ptr)` |
| `net_sendto(fd,buf,len,flags,ip,port)` | `0x805D4528` | ip/port host order, builds sockaddr |

- `0x805D4528` first does a non-blocking `select` for writability, then
  `sendto`; it is the proven send path.
- `0x805D43C8(0)` = UDP socket; `0x805D4458(fd,port)` binds (port host order).
  `0x805D4430` closes.  `0x8076D0A8` returns `&errno`.
- eCos sockaddr layout: `sin_len@0`, `sin_family@1`, `sin_port@2`,
  `sin_addr@4`.

**Consequence:** v25b/v26/v27 called the sender where the receiver belonged,
so no datagram was ever read.  v27 now receives on `0x80772D50` with
`sa_len` initialised to the buffer size before every call, and sends telemetry
through `0x805D4528`.

## v27 resident loader (fixed build)
- Source `s926_netloader27.s`; build `work/v27/build.py`; sender
  `work/v27/send.py`; passive listener `work/v27/watch.py`; offline test
  `work/v27/tasktest.py` (Unicorn, passes with the corrected ABI).
- Header (little-endian, 24 bytes): magic `NPY1`/`0x3159504E`, session u32,
  seq u16, nchunks u16, len u16, pad u16, payload_size u32, crc32 u32, data.
- Wire chunk: **8 data bytes** (24 + 8 = 32) for the first hardware test.
  The 32-byte receive buffer is a build-time choice, not a firmware limit
  (`recvfrom` only copies `min(len, datagram)`); it can be raised in v28 once
  receive is confirmed.
- Telemetry: 60 bytes, magic `NLR1`, sent to `192.168.1.1:20002` via the
  vendor send helper after bind, on control/packets, on load completion, on an
  errno change, and as a heartbeat while the receive loop is failing.
  Fields: `NLR1, ver, tstage, count, rv, errno, raw0, raw1, niter, chunk,
  session, rcvd, nchunks, loaded, probe`.
- `probe` is a loader word the loaded payload writes; it proves execution
  without network/graphics calls inside the paint hook.  In the current build
  it sits at `0x80A684C8` (`blob+0xDA4`) (**moves whenever the loader is
  rebuilt** — always regenerate `probe.bin` with `work/v27/buildprobe.py`
  afterwards).
- **Payload execution (2026-12-03, second fix):** the payload is copied into
  a fixed **cave exec buffer** `payload` at `0x80A685C4` (`blob+0xEA0`),
  3200 B, 32-byte aligned, and the heap staging buffer is freed after the
  copy.  The heap `jalr` never produced a probe write on hardware, while the
  cave is proven executable (the loader runs there).  Payloads larger than
  3200 B are rejected with stage `0x0BAE` and `probe=0x0BADxxxx` (top 16 bits `0BAD`, then the size).
- `call_payload` writes `probe = 0xDD000000|framecounter` immediately before
  the `jalr`, and set `probe = entry` at load time, so: `0xA5...` payload ran,
  `0xDD...` hook reached the call but the payload did not run, `0x80A685C4`
  no paint entered the dispatch.
- Task stages: 1 entered, 2 socket, 3 bound/waiting, 4 recv error,
  5 datagram, 6 payload loaded, 7 verifying CRC, 8 flushing caches,
  9 flushed, `0x0BAD` socket/bind failed.
- **Cache flush (re-fixed 2026-12-03):** the 2026-12-02 build froze on
  hardware with the `cache 0x15`/`0x10` *hit* ops.  `flush_fn` now uses the
  sequence the stage-1 bootloader itself runs on every boot after
  decompressing the app (stage1.dis `0x54D8`/`0x5530`): a D pass with
  `cache 0x1` (index writeback+invalidate), then an I pass with
  `cache 0x0` (index invalidate), 32 bytes per step.  Full 32-bit masks
  (`lui 0xffff / ori 0xffe0 / and`) fix the earlier `andi` truncation that
  turned `0x80C00000` into 0.  `synci` was never the problem; any cache op
  on address 0 was.
- **`s926_testpay27.s` bug (fixed):** it called `0x80772D50` (`recvfrom`)
  where it meant `0x80772BD0` (`sendto`).  Because the loader calls payloads
  from the paint hook, that blocked the UI thread forever.  It now sends once
  (guarded by a `done` word) with `tolen = 16` by value at `0x14(sp)`.
- OSD band 6,262,420x120: `V:27 T:.. N:.. S:<peer ip> D:<first word>`,
  `I:<recv calls> R:<rv> L:<loaded>`.
- Stream headroom ~128,880 B under the 3,396,828 B limit; k=0 LZ phase.

## Images (netloader27, rebuilt 2026-12-03, cave-exec build)
- `AZ_S926_V2.35_netloader27.bin` (4,988,984 B, sha256
  `e8ac2cab6623cc8e80767aa09f0f4b38054cacb4ad97d365a6a52a8ca165423f`).
- `W25Q64FV_az_america_s926_NETLOADER27.bin` (8 MiB, sha256
  `829451f9a58ed9bb9fae76e6cc477fffbbdea539ee4392e63127fde8cb30dbfc`).
- `work/v27/probe.bin` (24 B, sha256
  `1152ece691feb0a0eb8e7e1d21200fa6ab3a0caa15819f274fc427ab1a8fe679`),
  writes `0xA5000000|framecounter` to the loader probe word
  `0x80A684C8`.
- Build: `python3 work/v27/build.py` (parity `0x3259ba14`, stream
  3,268,188 B, margin +128,640 B, payload blob 6944 B, cave left 352 B;
  `tasktest.py` and `hooktest.py` pass).
- Chip needs `minipro -u` (write-protect bits); the earlier write plus
  readback matched byte-for-byte.

## Earlier builds, for the record
- The previously flashed v27 (sha256 `3b375826...18f538d`) called
  `0x80772BD0` in the receive loop, i.e. it *sent* 32 stack bytes to a zero
  sockaddr and showed `T:0004 R:FFFFFFFF`.
- v26 `T:0005 R:00000200` was also a send success, not a received datagram.
- The `0x163` ENOBUFS readouts came from those bogus sends, not from the
  32-byte receive buffer.

## Hardware result (2026-12-03): no hang, payload loaded

After flashing the rebuilt `NETLOADER27` and sending `probe.bin`:

```
V:27 T:0005 N:0000000E S:C0A80101 D:4E505931
I:0000000F R:00000018 L:1
```

`L:1` is the load-complete bit: CRC32 passed, the `cache 0x1`/`0x0` flush
returned, and the box stayed alive (OSD kept updating).  `T:0005` rather
than `T:0006` is only retransmitted chunks arriving after completion and
setting the stage before the duplicate check.  The remaining unknown is
whether the payload (`jalr` into the heap buffer) actually ran; the probe
word is only in telemetry (`+0x38`), not the OSD band.

### Follow-up: payload did not execute (same day)

`send.py work/v27/probe.bin` reached stages 7/8/9/6 with `rcvd=3/3` and
`loaded=1`, but `probe=00000000`.  The probe payload object is correct (no
relocations, `lui 0x80a7`/`sw -0x7b38` = `0x80A683F4`), so the `jalr` into the
malloc'd staging buffer is the suspect.  This produced the cave-exec build
above (payload copied to `0x80A685C4`, DD marker before the call); its
`probe=` values are the test, see the report §9.87 table.

### Cave-exec build on hardware (2026-12-03, third run)

`send.py work/v27/probe.bin` against `829451f9...`: stages 5 -> 7 -> 8 (twice)
-> 9 -> 6, `rcvd=3/3`, `L:1`, **one sender round** is enough, no hang.
The probe read right after the load is `0x80A685C4`, i.e. the `probe = entry`
value the completion path stores - the query beats the next paint pass, so it
is *not* the DD/A5 verdict.  `send.py` now classifies the word
(`describe_probe()`) and polls up to 8 times (~3 s) instead of 4.

OSD band read after the run:

```
V:27 T:0005 N:00000008 S:C0A80101 D:4E505931
I:00000009 R:00000018 L:1
```

`N:8`/`I:9` are post-load values and the band is painted only from
`draw_status` in the paint hook's `gated_draw` (the block right after the
`jalr`), so the hook has dispatched the payload since the load; the probe word
has been rewritten.  Whether the payload body ran (A5) or not (DD) needs one
read *after* a paint: `python3 work/v27/send.py --ping`.

## Next moves
0. The cave-exec image is flashed and loads (`L:1`); the only open question is
   the payload marker.  Run `python3 work/v27/send.py --ping` on the running
   box and read the classified `probe=` line.
1. If `probe=0xA5XXXXXX` ('payload executed, frame N'): the network-loaded
   payload milestone is closed; go to the renderer (item 5).
2. If `probe=0xDDXXXXXX`: the paint hook reached the `jalr` but the cave copy
   still did not run -> suspect instruction fetch/flush, not the network.
3. If `probe=0x80A685C4` (the entry address, unchanged) on a repeat poll: no
   paint entered `call_payload` since the load -> move the payload dispatch
   into the loader task instead of the paint hook.
4. If `probe=0x0BADxxxx` (top 16 bits `0BAD`, then the size): payload over 3200 B -> raise the cave buffer or find
   another zero run; do not exceed the cave end `0x80A693A4`.
5. Once `probe=0xA5...`: the loader milestone is complete.  Raise the receive
   buffer/chunk (v28) and start the Doom E1M1 renderer payload (v24 renderer
   was 2,834 B, so it fits the 3200 B exec buffer; the WAD is data, not code).
6. Faster alternative once the probe works: send a *second-stage loader* as
   the payload and iterate it in RAM; the resident v27 only has to receive and
   execute, not carry the whole transport forever.
7. Rebuild `probe.bin` with `work/v27/buildprobe.py` after any loader rebuild
   (the probe word moves; it is now `0x80A684C8`).
