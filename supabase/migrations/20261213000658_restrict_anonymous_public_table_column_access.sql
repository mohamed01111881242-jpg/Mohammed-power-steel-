
revoke all privileges on table public.organizations from anon;
revoke all privileges on table public.marketplace_products from anon;
revoke all privileges on table public.platform_ad_campaigns from anon;
revoke all privileges on table public.provider_reviews from anon;

grant select (
  id, name, account_type, description, city, phone, whatsapp_phone,
  specialties, service_areas, website_url, is_listed, is_verified
) on public.organizations to anon;

grant select (
  id, organization_id, title, description, category, sku, price_egp,
  compare_at_price_egp, image_url, stock_quantity, is_available,
  status, created_at, updated_at
) on public.marketplace_products to anon;

grant select (
  id, title, description, media_type, image_url, video_url,
  target_section, target_category, target_city, placement,
  cta_label, cta_url, status, starts_at, ends_at, priority
) on public.platform_ad_campaigns to anon;

grant select (
  id, request_id, provider_organization_id, rating, review_text,
  is_approved, created_at, updated_at, moderation_status
) on public.provider_reviews to anon;
