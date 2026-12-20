# Electrum-BTCQ

Electrum-BTCQ is a lightweight wallet for **BTCQ (Bitcoin Quantum Proof)**, a Bitcoin Core fork
whose coins can only be locked to post-quantum ML-DSA-65 keys (P2MLDSA, witness v2, addresses
`btcq1z...`). It is a fork of [Electrum](https://github.com/spesmilo/electrum) 4.9.0, MIT licence.
It is **not** made, endorsed or supported by Electrum Technologies GmbH or the Electrum developers;
please do not report Electrum-BTCQ problems upstream.

```
Licence:  MIT Licence (see LICENCE)
Homepage: https://btcquantumproof.com
Node:     https://github.com/btcqproof/btcq
Servers:  electrum.btcquantumproof.com  (mainnet 50002 SSL, testnet 51002 SSL)
```

## What is different from Electrum

- **ML-DSA-65 keys and signatures.** Wallets are created from an Electrum seed. Keys are derived
  exactly as in BTCQ Core: the BIP32 node `m/7333'/{0' mainnet, 1' testnet}/0'/{0' receive, 1' change}`
  is the secret of a chain, and key *i* is the ML-DSA-65 key pair generated from
  `TaggedHash("BTCQ/MLDSAKeyDerive", secret || ser32le(i))`. The same seed gives the same addresses in
  BTCQ Core's `mldsa()` descriptors. Signatures use the BIP341 message under the tag
  `BTCQ/MLDSASighash` and the context `BTCQ/P2MLDSA/v0`. ML-DSA-65 is the PQClean implementation that
  BTCQ Core vendors (`electrum/mldsa65_c`), built as `libbtcq_mldsa65`.
- ML-DSA has no public derivation, so the wallet file stores the derived witness programs
  (1,000 per chain when the wallet is created; more are added when you unlock the wallet).
  Watching-only wallets made from a master public key are therefore not available.
- **Networks:** BTCQ mainnet and `--testnet` (BTCQ testnet). Headers are checked for linkage and
  for the proof of work of directly mined blocks; ASERT targets and AuxPoW proofs are left to the
  server (as Electrum does on Bitcoin testnets). Chain choice is by length.
- **Not available:** Lightning, multisig, hardware wallets, 2FA, imported keys, BIP39/SLIP39 seeds,
  message signing and the upstream plugins. These need ML-DSA support that does not exist yet.
- Data directory: `~/.electrum-btcq` (Linux, macOS) or `%APPDATA%\Electrum-BTCQ` (Windows), so it
  never touches an Electrum wallet.

Review and audits are welcome: open an issue or a pull request.

## Downloads

Builds for Windows (installer and portable) and Linux (AppImage) are on the
[releases page](https://github.com/btcqproof/electrum/releases), with a signed `SHA256SUMS.asc`.

### macOS (from source)

There is no signed macOS app yet. On macOS (Apple Silicon or Intel) run it from the source tarball:

```
xcode-select --install                       # C compiler, once
tar xzf Electrum-BTCQ-1.0.0.tar.gz && cd Electrum-BTCQ-1.0.0
sh contrib/make_libmldsa65.sh macos          # builds electrum/libbtcq_mldsa65.dylib
python3 -m venv venv
venv/bin/pip install ".[gui,crypto]"
venv/bin/python run_electrum                 # add --testnet for the BTCQ testnet
```

The same steps work on Linux (`sh contrib/make_libmldsa65.sh linux`).

---

The rest of this file is the upstream Electrum README.

# Electrum - Lightweight Bitcoin client (upstream)

```
Licence: MIT Licence
Author: Thomas Voegtlin
Language: Python (>= 3.11)
Homepage: https://electrum.org/
```

[![Build Status](https://github.com/spesmilo/electrum/actions/workflows/builds.yml/badge.svg?branch=master)](https://github.com/spesmilo/electrum/actions/workflows/builds.yml)
[![Test coverage statistics](https://coveralls.io/repos/github/spesmilo/electrum/badge.svg?branch=master)](https://coveralls.io/github/spesmilo/electrum?branch=master)
[![Help translate Electrum online](https://d322cqt584bo4o.cloudfront.net/electrum/localized.svg)](https://crowdin.com/project/electrum)


## Getting started

_(If you've come here looking to simply run Electrum,
[you may download it here](https://electrum.org/#download).)_

Electrum itself is pure Python, and so are most of the required dependencies,
but not everything. The following sections describe how to run from source, but here
is a TL;DR:

```
$ sudo apt-get install libsecp256k1-dev
$ ELECTRUM_ECC_DONT_COMPILE=1 python3 -m pip install --user ".[gui,crypto]"
```

### Not pure-python dependencies

#### Qt GUI

If you want to use the Qt interface, install the Qt dependencies:
```
$ sudo apt-get install python3-pyqt6
```

#### QR code scanning

QR code recognition uses QtMultimedia and [zxing-cpp](https://github.com/zxing-cpp/zxing-cpp/):
```
$ sudo apt-get install python3-pyqt6.qtmultimedia libzxing3  # (or libzxing4)
```

#### libsecp256k1

For elliptic curve operations,
[libsecp256k1](https://github.com/bitcoin-core/secp256k1)
is a required dependency.

If you "pip install" Electrum, by default libsecp will get compiled locally,
as part of the `electrum-ecc` dependency. This can be opted-out of,
by setting the `ELECTRUM_ECC_DONT_COMPILE=1` environment variable.
For the compilation to work, besides a C compiler, you need at least:
```
$ sudo apt-get install automake libtool
```
If you opt out of the compilation, you need to provide libsecp in another way, e.g.:
```
$ sudo apt-get install libsecp256k1-dev
```

#### cryptography

Due to the need for fast symmetric ciphers,
[cryptography](https://github.com/pyca/cryptography) is required.
Install from your package manager (or from pip):
```
$ sudo apt-get install python3-cryptography
```

#### hardware-wallet support

If you would like hardware wallet support,
[see this](https://github.com/spesmilo/electrum-docs/blob/master/hardware-linux.rst).


### Running from tar.gz

If you downloaded the official package (tar.gz), you can run
Electrum from its root directory without installing it on your
system; all the pure python dependencies are included in the 'packages'
directory. To run Electrum from its root directory, just do:
```
$ ./run_electrum
```

You can also install Electrum on your system, by running this command:
```
$ sudo apt-get install python3-setuptools python3-pip
$ python3 -m pip install --user .
```

This will download and install the Python dependencies used by
Electrum instead of using the 'packages' directory.
It will also place an executable named `electrum` in `~/.local/bin`,
so make sure that is on your `PATH` variable.


### Development version (git clone)

_(For OS-specific instructions, see [here for Windows](contrib/build-wine/README_windows.md),
and [for macOS](contrib/osx/README_macos.md))_

Check out the code from GitHub:
```
$ git clone https://github.com/spesmilo/electrum.git
$ cd electrum
$ git submodule update --init
```

Run install (this should install dependencies):
```
$ python3 -m pip install --user -e .
```

Create translations (optional):
```
$ sudo apt-get install gettext
$ ./contrib/locale/build_locale.sh electrum/locale/locale electrum/locale/locale
```

Finally, to start Electrum:
```
$ ./run_electrum
```

### Run tests

Run unit tests with `pytest`:
```
$ pytest tests -v
```
(can be parallelized with `-n auto` option, using [`pytest-xdist`](https://github.com/pytest-dev/pytest-xdist) plugin)

To run a single file, specify it directly like this:
```
$ pytest tests/test_bitcoin.py -v
```

## Creating Binaries

- [Linux (tarball)](contrib/build-linux/sdist/README.md)
- [Linux (AppImage)](contrib/build-linux/appimage/README.md)
- [macOS](contrib/osx/README.md)
- [Windows](contrib/build-wine/README.md)
- [Android](contrib/android/Readme.md)


## Contributing

Any help testing the software, reporting or fixing bugs, reviewing pull requests
and recent changes, writing tests, or helping with outstanding issues is very welcome.
Implementing new features, or improving/refactoring the codebase, is of course
also welcome, but to avoid wasted effort, especially for larger changes,
we encourage discussing these on the issue tracker or IRC first.

Besides [GitHub](https://github.com/spesmilo/electrum),
most communication about Electrum development happens on IRC, in the
`#electrum` channel on Libera Chat. The easiest way to participate on IRC is
with the web client, [web.libera.chat](https://web.libera.chat/#electrum).

Please improve translations on [Crowdin](https://crowdin.com/project/electrum).
