-- Rollback for 2026-12-10_stock_valuation_category.sql
-- No data is dropped by this rollback: category_id and category_name are
-- simply removed again from the view. drug_categories and drugs.category_id
-- are untouched either way.
--
-- Run only if the new columns misbehave (e.g. an unexpected dependent object
-- broke). This restores v_drug_stock exactly as it was before.

create or replace view public.v_drug_stock with (security_invoker = true) as
 SELECT d.id AS drug_id,
    d.pharmacy_id,
    d.name,
    d.unit,
        CASE
            WHEN p.low_stock_days IS NOT NULL AND NOT d.reorder_custom AND rt.units > 0 THEN ceil(rt.units::numeric / rt.span::numeric * p.low_stock_days::numeric)::integer
            ELSE d.reorder_level
        END AS reorder_level,
    d.default_price,
    d.is_prescription,
    d.pack_size,
    d.pack_label,
    COALESCE(sum(b.quantity_remaining) FILTER (WHERE b.expiry_date >= CURRENT_DATE), 0::bigint) AS qty_in_stock,
    COALESCE(sum(b.quantity_remaining) FILTER (WHERE b.expiry_date < CURRENT_DATE), 0::bigint) AS qty_expired,
    min(b.expiry_date) FILTER (WHERE b.quantity_remaining > 0 AND b.expiry_date >= CURRENT_DATE) AS soonest_expiry,
    CASE WHEN staff_can('see_stock_value')
         THEN COALESCE(sum(b.quantity_remaining::numeric * b.cost_price) FILTER (WHERE b.expiry_date >= CURRENT_DATE), 0::numeric)
    END AS stock_value_cost,
    CASE WHEN staff_can('see_stock_value')
         THEN COALESCE(sum(b.quantity_remaining::numeric * b.sell_price) FILTER (WHERE b.expiry_date >= CURRENT_DATE), 0::numeric)
    END AS stock_value_retail,
    COALESCE(bool_or(b.expiry_unknown) FILTER (WHERE b.quantity_remaining > 0), false) AS has_unknown_expiry,
    d.control_class,
    d.reorder_level AS reorder_own,
    d.reorder_custom,
        CASE
            WHEN rt.units > 0 THEN round(rt.units::numeric / rt.span::numeric, 3)
            ELSE NULL::numeric
        END AS daily_rate,
        CASE
            WHEN rt.units > 0 THEN round(COALESCE(sum(b.quantity_remaining) FILTER (WHERE b.expiry_date >= CURRENT_DATE), 0::bigint)::numeric / (rt.units::numeric / rt.span::numeric), 1)
            ELSE NULL::numeric
        END AS days_left,
    d.barcode
   FROM drugs d
     JOIN pharmacies p ON p.id = d.pharmacy_id
     LEFT JOIN batches b ON b.drug_id = d.id AND b.quantity_remaining > 0
     LEFT JOIN LATERAL ( SELECT GREATEST(COALESCE(( SELECT sum(si.quantity) AS sum
                   FROM sale_items si
                     JOIN sales s ON s.id = si.sale_id
                  WHERE si.drug_id = d.id AND NOT s.voided AND s.sold_at >= (now() - '30 days'::interval)), 0::bigint) - COALESCE(( SELECT sum(r.quantity) AS sum
                   FROM returns r
                  WHERE r.drug_id = d.id AND r.created_at >= (now() - '30 days'::interval)), 0::bigint), 0::bigint) AS units,
            GREATEST(7::numeric, LEAST(30::numeric, ceil(EXTRACT(epoch FROM now() - d.created_at) / 86400::numeric)))::integer AS span
          WHERE p.low_stock_days IS NOT NULL) rt ON true
  WHERE d.active
  GROUP BY d.id, p.id, rt.units, rt.span;

grant select on public.v_drug_stock to authenticated;
