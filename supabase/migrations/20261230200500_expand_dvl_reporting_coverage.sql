-- Expand Farmers Connect reporting through the existing Ecofarms outbox.
-- Master-data and marketplace demand events are operational signals, not revenue.
create or replace function public.fc_queue_dvl_reporting_event()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_event_type text; v_event_id text; v_occurred_at timestamptz; v_payload jsonb;
begin
  v_occurred_at := coalesce(nullif(to_jsonb(new)->>'updated_at','')::timestamptz,nullif(to_jsonb(new)->>'created_at','')::timestamptz,now());
  if tg_table_name='fc_organizations' then
    v_event_type:=case when tg_op='INSERT' then 'organization.created' else 'organization.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','organization','organization_id',new.id,'organization_type',new.organization_type,'status',new.status,'country_code',new.country_code);
  elsif tg_table_name='fc_farmers' then
    v_event_type:=case when tg_op='INSERT' then 'farmer.registered' else 'farmer.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','farmer','organization_id',new.organization_id,'farmer_id',new.id,'farm_id',new.farm_id,'district',new.district,'community',new.community,'partnership_tier',new.partnership_tier,'status',new.status);
  elsif tg_table_name='fc_farms' then
    v_event_type:=case when tg_op='INSERT' then 'farm.registered' else 'farm.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','farm','organization_id',new.organization_id,'farm_id',new.id,'district',new.district,'community',new.community,'size_hectares',new.size_hectares,'status',new.status);
  elsif tg_table_name='fc_listings' then
    v_event_type:=case when tg_op='INSERT' then 'listing.created' else 'listing.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','marketplace_listing','organization_id',new.organization_id,'listing_id',new.id,'product_name',new.product_name,'category',new.category,'variety',new.variety,'available_quantity',new.available_quantity,'reserved_quantity',new.reserved_quantity,'quantity_unit',new.quantity_unit,'unit_price',new.unit_price,'currency',new.currency,'status',new.status);
  elsif tg_table_name='fc_buyer_demands' then
    v_event_type:=case when tg_op='INSERT' then 'buyer_demand.created' else 'buyer_demand.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','buyer_demand','organization_id',new.organization_id,'buyer_demand_id',new.id,'product_name',new.product_name,'quantity',new.quantity,'quantity_unit',new.quantity_unit,'needed_by',new.needed_by,'delivery_location',new.delivery_location,'status',new.status,'financial_scope','demand_not_order_or_revenue');
  elsif tg_table_name='fc_orders' then
    if new.status='inquiry' then return new; end if;
    v_event_type:=case when tg_op='INSERT' or (tg_op='UPDATE' and old.status='inquiry') then 'order.created' else 'order.updated' end;
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','marketplace_order','organization_id',new.organization_id,'order_id',new.id,'product_name',new.product_name,'quantity',new.quantity,'quantity_unit',new.quantity_unit,'unit_price',new.unit_price,'currency',new.currency,'transaction_type',new.transaction_type,'status',new.status,'requested_delivery_date',new.requested_delivery_date,'financial_scope','order_value_not_cash_received');
  elsif tg_table_name='fc_deliveries' then
    v_event_type:='delivery.updated';
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','marketplace_delivery','organization_id',new.organization_id,'delivery_id',new.id,'order_id',new.order_id,'delivery_reference',new.delivery_reference,'status',new.status,'delivered_at',new.delivered_at);
  elsif tg_table_name='fc_payment_records' then
    v_event_type:='payment.recorded';
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','marketplace_payment','organization_id',new.organization_id,'payment_id',new.id,'order_id',new.order_id,'amount',new.amount,'currency',new.currency,'payment_method',new.payment_method,'status',new.status,'financial_scope','recorded_payment_pending_reconciliation');
  elsif tg_table_name='fc_production_cycles' then
    v_event_type:='production.updated';
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','production_cycle','organization_id',new.organization_id,'production_cycle_id',new.id,'farm_id',new.farm_id,'farmer_id',new.farmer_id,'product_name',new.product_name,'variety',new.variety,'start_date',new.planting_or_start_date,'expected_harvest_date',new.expected_harvest_date,'area_hectares',new.area_hectares,'expected_quantity',new.expected_quantity,'quantity_unit',new.quantity_unit,'status',new.status,'financial_scope','production_volume_not_profit');
  elsif tg_table_name='fc_harvest_forecasts' then
    v_event_type:='production.updated';
    v_payload:=jsonb_build_object('source_system','farmers-connect','record_type','harvest_forecast','organization_id',new.organization_id,'harvest_forecast_id',new.id,'production_cycle_id',new.production_cycle_id,'expected_harvest_date',new.expected_harvest_date,'expected_quantity',new.expected_quantity,'quantity_unit',new.quantity_unit,'confidence',new.confidence,'financial_scope','forecast_not_realized_revenue');
  else return new;
  end if;
  v_event_id:='farmers-connect:'||tg_table_name||':'||new.id::text||':'||to_char(v_occurred_at at time zone 'UTC','YYYYMMDDHH24MISSUS');
  insert into public.ecofarms_dvl_event_outbox(event_id,event_type,occurred_at,payload) values(v_event_id,v_event_type,v_occurred_at,v_payload) on conflict(event_id) do nothing;
  return new;
end;
$function$;

drop trigger if exists fc_dvl_organization_event on public.fc_organizations;
create trigger fc_dvl_organization_event after insert or update on public.fc_organizations for each row execute function public.fc_queue_dvl_reporting_event();
drop trigger if exists fc_dvl_farmer_event on public.fc_farmers;
create trigger fc_dvl_farmer_event after insert or update on public.fc_farmers for each row execute function public.fc_queue_dvl_reporting_event();
drop trigger if exists fc_dvl_farm_event on public.fc_farms;
create trigger fc_dvl_farm_event after insert or update on public.fc_farms for each row execute function public.fc_queue_dvl_reporting_event();
drop trigger if exists fc_dvl_listing_event on public.fc_listings;
create trigger fc_dvl_listing_event after insert or update on public.fc_listings for each row execute function public.fc_queue_dvl_reporting_event();
drop trigger if exists fc_dvl_buyer_demand_event on public.fc_buyer_demands;
create trigger fc_dvl_buyer_demand_event after insert or update on public.fc_buyer_demands for each row execute function public.fc_queue_dvl_reporting_event();
