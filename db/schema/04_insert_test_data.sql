create or replace
procedure insert_test_data(value int)
language plpgsql as $$
declare

v_alphabet constant text := 'абвгдеёжзийклмнопрстуфхцчшщъыьэюя';

v_from date := (date_trunc('month', current_date) - interval '5 months')::date;

v_courier_phone_base bigint;

v_client_phone_base bigint;

v_categories uuid[];

v_addresses uuid[];

v_clients uuid[];

begin
    if value is null
or value < 1 then
        raise exception 'insert_test_data: value должен быть >= 1, получено %',
value;
end if;
    lock table courier,
client in share row exclusive mode;

select
    coalesce(max(substring(phone_number, 3)::bigint), 9000000000)
into
    v_courier_phone_base
from
    courier;

select
    coalesce(max(substring(phone_number, 3)::bigint), 9100000000)
into
    v_client_phone_base
from
    client;

with ins as (
insert
into
    product_category (product_category_name)
select
    substring(repeat(v_alphabet, 5) from 1 + floor(random()* 33)::int for 1 + floor(random()* 100)::int)
from
    generate_series(1, value) as gs(n)
    returning product_category_id
    )
select
    array_agg(product_category_id)
into
    v_categories
from
    ins;

with ins as (
insert
into
    address (street,
             house_number,
             apartment_office)
select
    substring(repeat(v_alphabet, 5) from 1 + floor(random()* 33)::int for 1 + floor(random()* 100)::int),
    substring(v_alphabet from 1 + floor(random()* 23)::int for 1 + floor(random()* 10)::int),
    case
        when random() >= 0.3 then
            substring(v_alphabet from 1 + floor(random()* 23)::int for 1 + floor(random()* 10)::int)
        end
from
    generate_series(1, value * 5) as gs(n)
    returning address_id
    )
select
    array_agg(address_id)
into
    v_addresses
from
    ins;

create temporary table gen_couriers on
commit drop as
select
    gs.n as seq,
    exts.uuid_generate_v4() as courier_id,
    case
        when gs.n = 1 then 'свободен'::courier_status
        else (enum_range(null::courier_status))[1 + floor(random()* cardinality(enum_range(null::courier_status)))::int]
end as status,
	v_from + floor(random()*(current_date-v_from + 1))::int as hire_date
from
	generate_series(1, value) as gs(n);
insert
into
    courier (courier_id,
             last_name,
             first_name,
             middle_name,
             phone_number,
             status,
             hire_date,
             dismissal_date)
select
    courier_id,
    substring(repeat(v_alphabet, 3) from 1 + floor(random()* 33)::int for 1 + floor(random()* 50)::int),
    substring(repeat(v_alphabet, 3) from 1 + floor(random()* 33)::int for 1 + floor(random()* 50)::int),
    substring(repeat(v_alphabet, 3) from 1 + floor(random()* 33)::int for 1 + floor(random()* 50)::int),
    '+7' || (v_courier_phone_base + seq)::text,
    status,
    hire_date,
    case
        when status = 'уволен' then hire_date + floor(random()*(current_date-hire_date + 1))::int
end
from
	gen_couriers;
with ins as (
insert
into
    client (login,
            password,
            phone_number)
select
    translate(replace(exts.uuid_generate_v4()::text, '-', ''), '0123456789abcdef', 'абвгдежзийклмноп') ||
    substring(v_alphabet from 1 for floor(random()* 19)::int),
    md5(random()::text),
    '+7' || (v_client_phone_base + gs.n)::text
from
    generate_series(1, value) as gs(n)
    returning client_id
    )
select
    array_agg(client_id)
into
    v_clients
from
    ins;

insert
into
    client_address (client_id,
                    address_id)
select
    v_clients[(gs.n-1)%value + 1],
    v_addresses[value + gs.n]
from
    generate_series(1, value * 4) as gs(n);

insert
into
    client_address (client_id,
                    address_id)
select
    v_clients[gs.n],
    v_addresses[value + 1 + floor(random()* value * 4)::int]
from
    generate_series(1, value) as gs(n)
where
    random() < 0.3 on
	conflict do nothing;
create temporary table gen_restaurants on
commit drop as
select
    gs.n as seq,
    exts.uuid_generate_v4() as restaurant_id,
    time '06:00' + floor(random()* 6)::int * interval '1 hour' as work_start
from
    generate_series(1, value) as gs(n);

create temporary table gen_products on
commit drop as
select
    gs.n as seq,
    exts.uuid_generate_v4() as product_id,
    r.restaurant_id,
    round((150 + random()* 1350)::numeric, 2) as price
from
    generate_series(1, value * 5) as gs(n)
        join gen_restaurants r on
        r.seq = (gs.n-1)%value + 1;

create temporary table gen_orders on
commit drop as
select
    exts.uuid_generate_v4() as order_id,
    1 + floor(random()* value)::int as courier_seq,
    1 + floor(random()* value * 4)::int as address_seq,
    1 + floor(random()* value)::int as restaurant_seq,
    1 + floor(random()* 5)::int as item_count,
    floor(random()* 5)::int as item_offset,
    random() as ts_part,
    case
        when random() < 0.6 then 'доставлен'::order_status
        else (enum_range(null::order_status))[1 + floor(random()* cardinality(enum_range(null::order_status)))::int]
end as status
from
	generate_series(1, value * 5) as gs(n);

create temporary table gen_items on
commit drop as
    with items as materialized (
select
	o.order_id,
	p.product_id,
	p.price,
	1 + floor(random()* 3)::int as quantity
from
	gen_orders o
cross join lateral generate_series(0, o.item_count-1) as gs(n)
join gen_products p on
	p.seq = o.restaurant_seq + ((o.item_offset + gs.n)%5)* value
    ),
totals as (
select
	order_id,
	greatest(1, ceil(1000 / sum(price * quantity))) as factor
from
	items
group by
	order_id
    )
select
    i.order_id,
    i.product_id,
    i.price,
    i.quantity * t.factor as quantity
from
    items i
        join totals t
             using (order_id);

create temporary table gen_order_data on
commit drop as
    with totals as (
select
	order_id,
	sum(price * quantity) as order_amount
from
	gen_items
group by
	order_id
    ),
dates as (
select
	o.order_id,
	c.courier_id,
	v_clients[(o.address_seq-1)%value + 1] as client_id,
	v_addresses[value + o.address_seq] as address_id,
	r.restaurant_id,
	t.order_amount,
	o.status,
	c.hire_date::timestamp + o.ts_part *
                 (least(coalesce((c.dismissal_date + 1)::timestamp, localtimestamp), localtimestamp)-c.hire_date::timestamp) as order_timestamp
from
	gen_orders o
join gen_couriers gc on
	gc.seq = o.courier_seq
join courier c on
	c.courier_id = gc.courier_id
join gen_restaurants r on
	r.seq = o.restaurant_seq
join totals t
		using (order_id)
    )
select
    d.*,
    case
        when status = 'доставлен' then
            least(order_timestamp +(20 + floor(random()* 70)::int)* interval '1 minute', localtimestamp)
        end as delivery_timestamp,
    case
        status when 'создан' then 'ожидает'::order_pay_status
               when 'отменён' then 'ошибка'::order_pay_status
               else 'оплачен'::order_pay_status
        end as pay_status
from
    dates d;

create temporary table gen_reviews on
commit drop as
    with candidates as (
select
	order_id,
	'заказ'::review_entity_type as entity_type,
	order_id as entity_id
from
	gen_order_data
union all
select
	order_id,
	'ресторан'::review_entity_type,
	restaurant_id
from
	gen_order_data
union all
select
	order_id,
	'блюдо'::review_entity_type,
	product_id
from
	gen_items
    )
select
    o.client_id,
    least(coalesce(o.delivery_timestamp, o.order_timestamp)+ random()* interval '3 days', localtimestamp) as review_timestamp,
    c.entity_id,
    c.entity_type,
    c.order_id,
    1 + floor(random()* 5)::int as rating
from
    candidates c
        join gen_order_data o
             using (order_id)
order by
    (o.status = 'доставлен') desc,
    random()
    limit value * 5;
insert
into
    restaurant (restaurant_id,
                restaurant_name,
                address_id,
                description,
                work_start,
                work_end,
                inn,
                ogrn,
                settlement_account,
                rating,
                status)
select
    r.restaurant_id,
    substring(repeat(v_alphabet, 5) from 1 + floor(random()* 33)::int for 1 + floor(random()* 100)::int),
    v_addresses[r.seq],
    substring(repeat(v_alphabet, 17) from 1 + floor(random()* 33)::int for 1 + floor(random()* 500)::int),
    r.work_start,
    r.work_start +(8 + floor(random()* 5)::int)* interval '1 hour',
    lpad(floor(random()* 10000000000)::bigint::text, 10, '0'),
    lpad(floor(random()* 10000000000000)::bigint::text, 13, '0'),
    lpad(floor(random()* 10000000000)::bigint::text, 10, '0') || lpad(floor(random()* 10000000000)::bigint::text, 10, '0'),
    a.rating,
    (enum_range(null::restaurant_status))[1 + floor(random()* cardinality(enum_range(null::restaurant_status)))::int]
from
    gen_restaurants r
    left join (
    select
    entity_id,
    round(avg(rating), 2) as rating
    from
    gen_reviews
    where
    entity_type = 'ресторан'
    group by
    entity_id) a
on
    a.entity_id = r.restaurant_id;

insert
into
    product (product_id,
             product_name,
             product_category_id,
             price,
             restaurant_id,
             photo_url,
             rating,
             status,
             description)
select
    p.product_id,
    substring(repeat(v_alphabet, 5) from 1 + floor(random()* 33)::int for 1 + floor(random()* 100)::int),
    v_categories[1 + floor(random()* value)::int],
    p.price,
    p.restaurant_id,
    case
        when random() >= 0.3 then 'https://cdn.foodexpress.ru/img/' || p.product_id::text || '.jpg'
        end,
    a.rating,
    (enum_range(null::product_status))[1 + floor(random()* cardinality(enum_range(null::product_status)))::int],
	substring(repeat(v_alphabet, 17) from 1 + floor(random()* 33)::int for 1 + floor(random()* 500)::int)
from
    gen_products p
    left join (
    select
    entity_id,
    round(avg(rating), 2) as rating
    from
    gen_reviews
    where
    entity_type = 'блюдо'
    group by
    entity_id) a
on
    a.entity_id = p.product_id;

insert
into
    "order" (order_id,
             courier_id,
             client_id,
             address_id,
             restaurant_id,
             order_timestamp,
             delivery_timestamp,
             order_amount,
             status,
             pay_status,
             description)
select
    order_id,
    courier_id,
    client_id,
    address_id,
    restaurant_id,
    order_timestamp,
    delivery_timestamp,
    order_amount,
    status,
    pay_status,
    case
        when random() < 0.2 then substring(repeat(v_alphabet, 5) from 1 + floor(random()* 33)::int for 1 + floor(random()* 100)::int)
        end
from
    gen_order_data;

insert
into
    order_structure (order_id,
                     product_id,
                     quantity)
select
    order_id,
    product_id,
    quantity
from
    gen_items;

insert
into
    payment (order_id,
             pay_type,
             amount,
             transaction_id,
             payment_timestamp,
             status)
select
    o.order_id,
    (enum_range(null::payment_type))[1 + floor(random()* cardinality(enum_range(null::payment_type)))::int],
	o.total_amount,
	translate(replace(o.order_id::text, '-', ''), '0123456789abcdef', 'абвгдежзийклмноп') ||
               substring(repeat(v_alphabet, 2) from 1 for floor(random()* 33)::int),
	least(o.order_timestamp +(1 + floor(random()* 10)::int)* interval '1 minute', localtimestamp),
	case
		o.pay_status when 'оплачен' then 'успех'::payment_status
		when 'ошибка' then 'ошибка'::payment_status
		else 'в_обработке'::payment_status
end
from
	"order" o
join gen_orders g on
	g.order_id = o.order_id;

insert
into
    review (client_id,
            review_timestamp,
            entity_id,
            entity_type,
            order_id,
            description,
            photo_url,
            rating)
select
    client_id,
    review_timestamp,
    entity_id,
    entity_type,
    order_id,
    case
        when random() >= 0.2 then substring(repeat(v_alphabet, 17) from 1 + floor(random()* 33)::int for 1 + floor(random()* 500)::int)
        end,
    case
        when random() >= 0.7 then 'https://cdn.foodexpress.ru/img/' || exts.uuid_generate_v4()::text || '.jpg'
        end,
    rating
from
    gen_reviews;
-- Коэффициент месяца зависит от числа доставок предыдущего месяца.
create temporary table gen_salary on
commit drop as
    with monthly as (
select
	c.courier_id,
	gs.salary_month,
	count(o.order_id) as delivery_count,
	coalesce(sum(o.commission), 0) as commission
from
	gen_couriers gc
join courier c on
	c.courier_id = gc.courier_id
cross join generate_series(v_from::timestamp, date_trunc('month', localtimestamp), interval '1 month') as gs(salary_month)
left join "order" o on
	o.courier_id = c.courier_id
		and o.status = 'доставлен'
		and o.order_timestamp >= gs.salary_month
		and o.order_timestamp < gs.salary_month + interval '1 month'
	where
		c.dismissal_date is null
		or gs.salary_month <= date_trunc('month', c.dismissal_date)
	group by
		c.courier_id,
		gs.salary_month
    ),
coefficients as (
select
	*,
	case
		when delivery_count <= 150 then 0.1
		when delivery_count <= 250 then 0.2
		when delivery_count <= 500 then 0.3
		else 0.5
	end as next_coefficient
from
	monthly
    )
select
    *,
    lag(next_coefficient, 1, 0.1) over (partition by courier_id
order by
	salary_month) as coefficient_used
from
    coefficients;

insert
into
    courier_pay (year,
                 month,
                 courier_id,
                 amount,
                 coefficient_used)
select
    extract(year from salary_month)::int,
    extract(month from salary_month)::int,
    courier_id,
    round(coefficient_used * commission, 2),
    coefficient_used
from
    gen_salary;

update
    courier c
set
    coefficient = s.next_coefficient
    from
	gen_salary s
where
    c.courier_id = s.courier_id
  and c.status <> 'уволен'
  and s.salary_month = date_trunc('month', localtimestamp)
  and c.coefficient is distinct
from
    s.next_coefficient;

drop table gen_salary,
    gen_reviews,
    gen_order_data,
    gen_items,
    gen_orders,
    gen_products,
    gen_restaurants,
    gen_couriers;
end $$;
