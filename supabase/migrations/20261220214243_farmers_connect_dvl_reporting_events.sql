-- Route Farmers Connect operational events into the existing Ecofarms -> DVL Management Hub outbox.
-- Farmers Connect remains the operational source of truth; only minimal reporting events are forwarded.
-- Financial amounts are explicitly scoped so orders, invoices, recorded payments and forecasts are not
-- misrepresented as settled cash or profit.

create or replace function public.fc_queue_dvl_reporting_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_event_type text;
  v_event_id text;
  v_occurred_at timestamptz;
  v_payload jsonb;
  v_record_id text;
begin
  v_record_id := new.id::text;
  v_occurred_at := coalesce(
    nullif(to_jsonb(new)->>'updated_at','')::timestamptz,
    nullif(to_jsonb(new)->>'created_at','')::timestamptz,
    now()
  );

  if tg_table_name = 'fc_orders' then
    -- An inquiry is not an order. Report only once it becomes a reservation/order.
    if new.status = 'inquiry' then
      return new;
    end if;
    v_event_type := case
      when tg_op = 'INSERT' or (tg_op = 'UPDATE' and old.status = 'inquiry')
        then 'order.created'
      else 'order.updated'
    end;
    v_payload := jsonb_build_object(
      'source_system','farmers-connect',
      'record_type','marketplace_order',
      'organization_id',new.organization_id,
      'order_id',new.id,
      'product_name',new.product_name,
      'quantity',new.quantity,
      'quantity_unit',new.quantity_unit,
      'unit_price',new.unit_price,
      'currency',new.currency,
      'transaction_type',new.transaction_type,
      'status',new.status,
      'requested_delivery_date',new.requested_delivery_date,
      'financial_scope','order_value_not_cash_received'
    );
  elsif tg_table_name = 'fc_deliveries' then
    v_event_type := 'delivery.updated';
    v_payload := jsonb_build_object(
      'source_system','farmers-connect',
      'record_type','marketplace_delivery',
      'organization_id',new.organization_id,
      'delivery_id',new.id,
      'order_id',new.order_id,
      'delivery_reference',new.delivery_reference,
      'status',new.status,
      'delivered_at',new.delivered_at
    );
  elsif tg_table_name = 'fc_payment_records' then
    v_event_type := 'payment.recorded';
    v_payload := jsonb_build_object(
      'source_system','farmers-connect',
      'record_type','marketplace_payment',
      'organization_id',new.organization_id,
      'payment_id',new.id,
      'order_id',new.order_id,
      'amount',new.amount,
      'currency',new.currency,
      'payment_method',new.payment_method,
      'status',new.status,
      'financial_scope','recorded_payment_pending_reconciliation'
    );
  elsif tg_table_name = 'fc_production_cycles' then
    v_event_type := 'production.updated';
    v_payload := jsonb_build_object(
      'source_system','farmers-connect',
      'record_type','production_cycle',
      'organization_id',new.organization_id,
      'production_cycle_id',new.id,
      'farm_id',new.farm_id,
      'farmer_id',new.farmer_id,
      'product_name',new.product_name,
      'variety',new.variety,
      'start_date',new.planting_or_start_date,
      'expected_harvest_date',new.expected_harvest_date,
      'area_hectares',new.area_hectares,
      'expected_quantity',new.expected_quantity,
      'quantity_unit',new.quantity_unit,
      'status',new.status,
      'financial_scope','production_volume_not_profit'
    );
  elsif tg_table_name = 'fc_harvest_forecasts' then
    v_event_type := 'production.updated';
    v_payload := jsonb_build_object(
      'source_system','farmers-connect',
      'record_type','harvest_forecast',
      'organization_id',new.organization_id,
      'harvest_forecast_id',new.id,
      'production_cycle_id',new.production_cycle_id,
      'expected_harvest_date',new.expected_harvest_date,
      'expected_quantity',new.expected_quantity,
      'quantity_unit',new.quantity_unit,
      'confidence',new.confidence,
      'financial_scope','forecast_not_realized_revenue'
    );
  else
    return new;
  end if;

  v_event_id := 'farmers-connect:' || tg_table_name || ':' || v_record_id || ':' ||
    to_char(v_occurred_at at time zone 'UTC','YYYYMMDDHH24MISSUS');

  insert into public.ecofarms_dvl_event_outbox(event_id,event_type,occurred_at,payload)
  values (v_event_id,v_event_type,v_occurred_at,v_payload)
  on conflict (event_id) do nothing;

  return new;
end;
$function$;

revoke execute on function public.fc_queue_dvl_reporting_event() from anon, authenticated, public;

drop trigger if exists fc_dvl_order_event on public.fc_orders;
create trigger fc_dvl_order_event
after insert or update on public.fc_orders
for each row execute function public.fc_queue_dvl_reporting_event();

drop trigger if exists fc_dvl_delivery_event on public.fc_deliveries;
create trigger fc_dvl_delivery_event
after insert or update on public.fc_deliveries
for each row execute function public.fc_queue_dvl_reporting_event();

drop trigger if exists fc_dvl_payment_event on public.fc_payment_records;
create trigger fc_dvl_payment_event
after insert or update on public.fc_payment_records
for each row execute function public.fc_queue_dvl_reporting_event();

drop trigger if exists fc_dvl_production_event on public.fc_production_cycles;
create trigger fc_dvl_production_event
after insert or update on public.fc_production_cycles
for each row execute function public.fc_queue_dvl_reporting_event();

drop trigger if exists fc_dvl_harvest_forecast_event on public.fc_harvest_forecasts;
create trigger fc_dvl_harvest_forecast_event
after insert or update on public.fc_harvest_forecasts
for each row execute function public.fc_queue_dvl_reporting_event();
