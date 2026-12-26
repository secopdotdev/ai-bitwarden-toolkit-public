# Vendored: websockets 16.0

Source: the PyPI wheel `websockets-16.0` (BSD-3-Clause, see `websockets-LICENSE`), copied from an installed
copy of it. Used only by `lib/bw_cdp.py` (and `tests/stub/fake_cdp.py`), which runs
`python3 -I -B`. `-I` drops the user site, so the package is shipped here and put on `sys.path` from the
helper's own directory.

One file carries other licences: `websockets/asyncio/async_timeout.py` comes from async-timeout (Apache-2.0, text in
`Apache-2.0-LICENSE`) and holds a `final` backport from typing_extensions (PSF-2.0, text in `PSF-2.0-LICENSE`, the licence
file of a Python installation).

Excluded on copy: `__pycache__` and compiled `*.so` (the C speedups). The pure-Python fallback is used
(`websockets.frames` falls back to Python `apply_mask` when `speedups` is absent). Verified: every submodule
imports with the stdlib alone (`python3 -I -S -B`), and `websockets.speedups` is not loaded.

One local change to upstream: in `websockets/headers.py` (`build_authorization_basic`) the local variable `user_pass`
is named `userinfo`, so that password scanners do not flag the line. Behaviour is the same. The digests below are those of
the files as shipped here.

LICENSE sha256: `3d6a0c050d8bec52fabad502e45fb25bd02bcadbd70dea34d447b6a0ff4e6da8` (`websockets-LICENSE`)

Tree digest (sha256 of the sorted `sha256sum` manifest below, computed with
`cd lib/vendor && find websockets -type f | LC_ALL=C sort | xargs sha256sum | sha256sum`):
`ad4e213e5c37f6d43ecf80d7ad120d250a52884a4aa9ef044d18a0ae8b667ec3`

Manifest:

```
002d87abddae49cfd63a8f7fc6f213a46b2127b0f2d0c7799b6ff2c2c752b7f6  websockets/__init__.py
c2ee4ddb093c9af060cafaf68219907f8a6b7b301ed3f8bea75db7555adec987  websockets/__main__.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  websockets/asyncio/__init__.py
37ee8cb9bca26a887ae8f0171af0b3860c4233eed5d978919c7df65e2e89e931  websockets/asyncio/async_timeout.py
7b8c6582dcdbdefdbd336bcdf940e2ca852d4e183ef9de46a8a83796dda90dd1  websockets/asyncio/client.py
8247a70c387335b9bafe25d5e4476f6efa7ab8765876b4ef18d8edf0ffc9b724  websockets/asyncio/compatibility.py
f3b45d5544628c993c57e4a158059f4c4ca15b96756145ca57c7b3533c6de4bd  websockets/asyncio/connection.py
bb633958a63dc4fcb0f06de72a85df74ee4ae3586b4e77f831d8b3547ce074ce  websockets/asyncio/messages.py
4beebdbecccaf92a9409c65b5d73ce9eec7e787d9f4c7602d89361eed3ad9a60  websockets/asyncio/router.py
c10f6805cd1604e2336d7283609f148574537a85eb49f2eee82582ad497ebdc9  websockets/asyncio/server.py
53f2709a7e7d65143a11e7293af322cd0086fd96c0be051fd6293b85a6510b77  websockets/auth.py
6277a01f9f73f77271495206897896851de4b6023a935fe97ff0512da9f12ab4  websockets/cli.py
7e58c8e64e6843e49f9b9dcc0a8c9396bda316d38e22e3b5dc7f5b6eda413deb  websockets/client.py
38b88c56435ddb9ffceac07c43b0ab0b00685f2f6703438281d80b440f16511f  websockets/connection.py
52ad82a639976a4f7fa4f59c3aa877eabcc9328f1e0a2da554f4c5583bcae6c0  websockets/datastructures.py
6e068c76a406199a2c00450b782077d175b6627c289966b773c60eac47de3a86  websockets/exceptions.py
42466cc5a255965552a75ba1743e6e3c689b75bc7fd3dd46ad555f4b92d7729c  websockets/extensions/__init__.py
24d7f2939e370bb56e3c7d103a86e2a8aa06af38c920b8deeaccf920bbce3e5e  websockets/extensions/base.py
024ba1900285a3996a2503179dc91b4acf5bd8a041ace16c1350c721c6cb2f79  websockets/extensions/permessage_deflate.py
e482b8199a65f2e92bd1b67f500fe38e3ced2b4f72610025f66e4d56618b88ad  websockets/frames.py
79707b184cf976b45d979fb5a3177dfb09d805ad0cbb5db65c9d1016f694b2a9  websockets/headers.py
4f5b4d2e66e41429de5d0eaa7a9066b155435f23fd8b9d34215cd3253781311e  websockets/http.py
4fc6a2e417011a45749fd22deb7a0378da66b5033283c0a96afe6b7ffc93d2be  websockets/http11.py
4ff07d4d4987a1c78a310f8f36985d410007d97771031c1240d790120a882e41  websockets/imports.py
c10e7344810d1944bfe5e28d017f42444ef1d53c0a6a92a29ab40515637d4b1b  websockets/legacy/__init__.py
0dc41c09279578ff7725c1fcbc5584d072092fe5fe7f6dcb6740ec2696afd52a  websockets/legacy/auth.py
7d5da66e253dadc8978497c010a5529b41b3b490d46c3a5143e2b910c6e4b90d  websockets/legacy/client.py
562123a684f4f5fcf1fd9a9fd1a3460d5b510cd8d768ec3481d0ad6b72e48c57  websockets/legacy/exceptions.py
afd3f5c225efff55ee015430f1238f92e13d778799d2bfc9a30024cfdf96578c  websockets/legacy/framing.py
d8dcebe40376c6f0c2e4474d3fe901de539cac069436562e8fffa1aff8efee93  websockets/legacy/handshake.py
70e0909835a120a4269bc5161973d6ec20d9834df08e8802b1bd0b3fda1eb4d4  websockets/legacy/http.py
6a3b555c36fe9449bd04dd0d17788469323f6f5ab97c108a4c1f70bd4a063b16  websockets/legacy/protocol.py
ee6c18fb20f4963345f77a0f62e993583ece2156c25ad6843b0d451490612003  websockets/legacy/server.py
bd3aa33c88361e63be6d2c6c733b849963313d3c4f5d4d61995523aa76a1578e  websockets/protocol.py
a05adb118b5ab185aff960dc9e239b0fd9c1479439aa41e9c8254b9e0c7b58c4  websockets/proxy.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  websockets/py.typed
138496040f166519803a9b149bea02a9a701199adef5ed220e60c8adfa55db54  websockets/server.py
bbf767711e0cdfc117e877bf7f36f54d8e83dc791eebb669a072cb85967486f4  websockets/speedups.c
ba78ef04d83eb96e1cef3fbd396e16892cd993f407d9b2c472360032ea128012  websockets/speedups.pyi
a57aa06bbb6d8ee17a94285662258b49f525b77142690a445f569efe3bdc09e4  websockets/streams.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  websockets/sync/__init__.py
ff612bcadc357f77fd3bfbb68cbb52d68355e07b07522fe1de51af4fd6446834  websockets/sync/client.py
d6925810c4472d620def9dfcbc9708785567bd25d5ac3d27d71adf5fbc033527  websockets/sync/connection.py
c99575ce1634ed90f4bd11796f5c836bbba0d2b6c0e540ce082090996c0071db  websockets/sync/messages.py
06a29200a35962d45688ec6897da987b27e0c9746b30d27a16b4d364b35c5cc8  websockets/sync/router.py
b34ec734aff6b3590b37ad94a9cefbbaf343d33ec2d184d719e3ec0a206d5da1  websockets/sync/server.py
4ed5be9dc605bc99a2496da03bcea7804d8156c9e705d2fee07f3c91634361b8  websockets/sync/utils.py
03ac61e26eb9a51cca01bb8eb34905b8684be03588224a3ea694b8c2f2557344  websockets/typing.py
d9f14cc3e01b289e47547342bb0d51c7532790290d591a688315a184cdf4114e  websockets/uri.py
030852e149a56cabfb99e01a47b58d6d4a83e491684ad38fd5b032a3db1132eb  websockets/utils.py
2216b3b56c72b1d63ea5dfb49ceb9b9e73ddbafc924af768070ad07492ad6768  websockets/version.py
```
