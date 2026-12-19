# Commercial tenant logo storage

Migration `20261219001100_commercial_logo_storage.sql` creates the `commercial-logos` public-read bucket.
Uploads are limited to PNG, JPEG and WebP, maximum 2 MiB. Object path must be exactly
`<tenant-uuid>/logo.<extension>`. Storage insert/update/delete policies require an active
`tenant_owner` or `company_admin` membership for that tenant. Public read is intentional
because the logo is shown to customers on the company's public storefront.

Apply the migration only after reviewing it in the isolated test environment. No production
bucket or migration has been created by this change.
