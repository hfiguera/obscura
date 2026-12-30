# Evaluation Entity Taxonomy

This mapping is implemented in `Obscura.Eval.EntityMapping`.
Mapping an external label does not mean every profile recognizes it. Stable
profile coverage is defined by `Obscura.Profile` and enforced during evaluation
by `Obscura.Eval.Profile`.

| Presidio / Presidio-Research | Obscura | Stable profile coverage |
| --- | --- | --- |
| `EMAIL_ADDRESS` | `:email` | All four stable profiles |
| `PHONE_NUMBER` | `:phone` | All four stable profiles |
| `CREDIT_CARD` | `:credit_card` | All four stable profiles |
| `IBAN_CODE` | `:iban` | All four stable profiles |
| `US_SSN` | `:us_ssn` | All four stable profiles |
| `IP_ADDRESS` | `:ip_address` | All four stable profiles |
| `DOMAIN_NAME` | `:domain` | All four stable profiles |
| `URL` | `:url` | All four stable profiles |
| `PERSON` | `:person` | All four stable profiles |
| `ORGANIZATION` | `:organization` | All four stable profiles |
| `GPE` | `:location` | All four stable profiles |
| `LOCATION` | `:location` | All four stable profiles |
| `STREET_ADDRESS` / `ADDRESS` | `:street_address` | All four stable profiles |
| `DATE_TIME` | `:date_time` | All four stable profiles |
| `TITLE` | `:title` | All four stable profiles |
| `NRP` | `:nationality` | Mapped; no stable profile coverage |
| `AGE` | `:age` | Mapped; no stable profile coverage |
| `ZIP_CODE` | `:zip_code` | Mapped; no stable profile coverage |
| `US_DRIVER_LICENSE` | `:us_driver_license` | Mapped; no stable profile coverage |

The default profile is `:fast`. Evaluation reports list unsupported entities separately.
