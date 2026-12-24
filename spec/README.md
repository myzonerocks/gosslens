# Specifications

A format in this directory is defined by its specification, not by the code
that reads it. Where an implementation and a published edition disagree, the
implementation is the defect.

Each edition is a directory named for its version. A published edition is
immutable: a correction that changes what conforms is a new edition, and a
correction that changes nothing normative is an erratum recorded in the
edition's own text. Nothing outside an edition directory is normative.

Every edition ships test vectors beside its text. The vectors are not
illustrations: the engine's own tests read them and refuse to build when the
implementation and a vector disagree, so a claim in the text that nothing
exercises cannot survive.

The key words MUST, MUST NOT, REQUIRED, SHALL, SHALL NOT, SHOULD, SHOULD NOT,
RECOMMENDED, MAY and OPTIONAL in these documents are to be interpreted as
described in BCP 14 (RFC 2119, RFC 8174) when, and only when, they appear in
all capitals.

| Edition | Format | Text | Vectors |
|---|---|---|---|
| `get-1.0` | Goss Edit Template | [get/1.0/get-1.0.md](get/1.0/get-1.0.md) | [get/1.0/vectors.json](get/1.0/vectors.json) |
| `glf-1.0` | Goss Lens Format | [glf/1.0/glf-1.0.md](glf/1.0/glf-1.0.md) | [glf/1.0/vectors.json](glf/1.0/vectors.json), [glf/1.0/nodes.json](glf/1.0/nodes.json), [glf/1.0/node-fields.json](glf/1.0/node-fields.json) |
| `gsp-1.0` | Goss Perception Record | [gsp/1.0/gsp-1.0.md](gsp/1.0/gsp-1.0.md) | [gsp/1.0/vectors.json](gsp/1.0/vectors.json) |

SPDX-License-Identifier: Apache-2.0
