# SAML 2.0 schemas for the metadata tests

The XML Schemas the identity provider's metadata is validated against with
`xmllint --schema saml-schema-metadata-2.0.xsd --nonet`
(`test/saml_identity_provider_test.dart`):

| File | Source |
| --- | --- |
| `saml-schema-metadata-2.0.xsd` | `https://docs.oasis-open.org/security/saml/v2.0/saml-schema-metadata-2.0.xsd` |
| `saml-schema-assertion-2.0.xsd` | `https://docs.oasis-open.org/security/saml/v2.0/saml-schema-assertion-2.0.xsd` |
| `xmldsig-core-schema.xsd` | `https://www.w3.org/TR/2002/REC-xmldsig-core-20020212/xmldsig-core-schema.xsd` |
| `xenc-schema.xsd` | `https://www.w3.org/TR/2002/REC-xmlenc-core-20021210/xenc-schema.xsd` |
| `xml.xsd` | `https://www.w3.org/2001/xml.xsd` |

Each file is as published except for its `schemaLocation` attributes, which
name the local copies beside it instead of the URLs, so the validation runs
without the network (`--nonet`).
