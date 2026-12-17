# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
FROM gcr.io/oss-fuzz-base/base-builder-go@sha256:7c0be462fbbc00d0ae42c413b263b489b335d05972181328ac1f7e4ccdf30403
COPY tools/amnezia $SRC/amnezia
COPY .clusterfuzzlite/build.sh $SRC/
WORKDIR $SRC/amnezia
