# Vendored libyara

- Upstream: https://github.com/VirusTotal/yara, tag `v4.5.8` (tag object `84b0e3cc0e42f8f8e6b84d19c97ec3ac6ff8aee8`)
- Tarball `v4.5.8.tar.gz`, SHA-256 `c322414975ff6f701149856613afdcd92a7e6939c284c798ae3c85618197efaa`, fetched 2026-12-11
- License: BSD-3-Clause (`COPYING`)
- Copied unchanged: `libyara/*.c *.h`, `libyara/include/`, `libyara/tlshc/`, `libyara/proc/none.c`, `libyara/modules/module_list`,
  and the module sources `tests elf math time console string hash macho pe/pe.c pe/pe_utils.c`.
- Added by Sweep: `libyara/include/module.modulemap` (exposes only `yara.h` to Swift) and this file.
- Build options (Package.swift): `HASH_MODULE` (CommonCrypto), `BUCKETS_128` + `CHECKSUM_1B` (TLSH, as upstream's configure), `MACHO_MODULE`, `USE_NO_PROC` (no process scanning), no OpenSSL,
  so `pe` builds without Authenticode. Warnings in this vendored code are silenced with `-w`; Sweep's own code keeps warnings-as-errors.
