create or replace
function get_statistic()
returns table (
    restaurant_name varchar,
    best_product_name varchar,
    total_amount numeric,
    avg_amount numeric,
    best_user varchar
)
language sql stable as $$
    with ord as materialized (
select
	order_id,
	restaurant_id,
	client_id,
	total_amount
from
	"order"
where
	status = 'доставлен'
    ),
sums as (
select
	restaurant_id,
	sum(total_amount) as total_amount,
	round(avg(total_amount), 2) as avg_amount
from
	ord
group by
	restaurant_id
    ),
product_totals as (
select
	o.restaurant_id,
	p.product_id,
	p.product_name,
	sum(os.quantity) as quantity
from
	ord o
join order_structure os on
	os.order_id = o.order_id
join product p on
	p.product_id = os.product_id
group by
	o.restaurant_id,
	p.product_id,
	p.product_name
    ),
best_prod as (
select
	restaurant_id,
	(array_agg(product_name order by quantity desc, product_id))[1] as product_name
from
	product_totals
group by
	restaurant_id
    ),
client_totals as (
select
	o.restaurant_id,
	c.client_id,
	c.login,
	count(*) as order_count
from
	ord o
join client c on
	c.client_id = o.client_id
group by
	o.restaurant_id,
	c.client_id,
	c.login
    ),
best_cli as (
select
	restaurant_id,
	(array_agg(login order by order_count desc, client_id))[1] as login
from
	client_totals
group by
	restaurant_id
    )
select
    r.restaurant_name,
    bp.product_name,
    s.total_amount,
    s.avg_amount,
    bc.login
from
    restaurant r
        left join sums s on
        s.restaurant_id = r.restaurant_id
        left join best_prod bp on
        bp.restaurant_id = r.restaurant_id
        left join best_cli bc on
        bc.restaurant_id = r.restaurant_id;

$$;
