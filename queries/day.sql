WITH fby AS (
    SELECT
        device_query_time,
        time_to_station,
        LAG(time_to_station) OVER (
            PARTITION BY device_query_time
            ORDER BY time_to_station
        ) AS previous_time_to_station
    FROM arrivals
    WHERE station = 'FBY'
      AND COALESCE(direction, 'N/A') != 'inbound'
),
snapshot_metrics AS (
    SELECT
        device_query_time,
        CASE
            WHEN COUNT(*) <= 1 THEN NULL
            ELSE ROUND(
                SUM(COALESCE(time_to_station - previous_time_to_station, 0))
                    / (COUNT(*) - 1),
                1
            )
        END AS headway,
        CASE
            WHEN COUNT(*) <= 1 THEN NULL
            ELSE ROUND(
                SUM(COALESCE(
                    (time_to_station - previous_time_to_station)
                    * (time_to_station - previous_time_to_station),
                    0
                ))
                / (2 * SUM(COALESCE(time_to_station - previous_time_to_station, 0))),
                1
            )
        END AS wait_time
    FROM fby
    GROUP BY device_query_time
),
daily_metrics AS (
    SELECT
        DATE(device_query_time) AS kpi_date,
        AVG(headway) AS headway,
        AVG(wait_time) AS wait_time
    FROM snapshot_metrics
    GROUP BY DATE(device_query_time)
),
recent_days AS (
    SELECT *
    FROM daily_metrics
    ORDER BY kpi_date DESC
    LIMIT 5
),
day_kpis AS (
    SELECT
        kpi_date,
        headway,
        wait_time,
        CASE
            WHEN headway IS NULL OR wait_time IS NULL THEN NULL
            ELSE MAX(wait_time - headway / 2.0, 0)
        END AS excess_wait_time,
        AVG(headway) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN 1 FOLLOWING AND 4 FOLLOWING
        ) AS previous_headway,
        AVG(wait_time) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN 1 FOLLOWING AND 4 FOLLOWING
        ) AS previous_wait_time,
        AVG(CASE
            WHEN headway IS NULL OR wait_time IS NULL THEN NULL
            ELSE MAX(wait_time - headway / 2.0, 0)
        END) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN 1 FOLLOWING AND 4 FOLLOWING
        ) AS previous_excess_wait_time,
        COUNT(*) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN CURRENT ROW AND 4 FOLLOWING
        ) AS sample_count,
        COUNT(headway) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN CURRENT ROW AND 4 FOLLOWING
        ) AS headway_count,
        COUNT(wait_time) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN CURRENT ROW AND 4 FOLLOWING
        ) AS wait_time_count,
        COUNT(CASE
            WHEN headway IS NULL OR wait_time IS NULL THEN NULL
            ELSE 1
        END) OVER (
            ORDER BY kpi_date DESC
            ROWS BETWEEN CURRENT ROW AND 4 FOLLOWING
        ) AS excess_wait_time_count
    FROM recent_days
),
kpi_rows AS (
    SELECT
        1 AS position,
        'Avg. Headway' AS kpi_name,
        CASE
            WHEN headway IS NULL THEN 'N/A mins'
            ELSE printf('%.1f mins', headway / 60.0)
        END AS kpi_value,
        CASE
            WHEN headway IS NULL OR previous_headway IS NULL
              OR headway_count != sample_count THEN 'Delay likely'
            ELSE
                CASE WHEN headway - previous_headway > 0 THEN '+' ELSE '' END
                || printf('%.1f mins', (headway - previous_headway) / 60.0)
        END AS kpi_delta
    FROM day_kpis
    WHERE kpi_date = (SELECT MAX(kpi_date) FROM recent_days)

    UNION ALL

    SELECT
        2,
        'Avg. Wait Time',
        CASE
            WHEN wait_time IS NULL THEN 'N/A mins'
            ELSE printf('%.1f mins', wait_time / 60.0)
        END,
        CASE
            WHEN wait_time IS NULL OR previous_wait_time IS NULL
              OR wait_time_count != sample_count THEN 'Delay likely'
            ELSE
                CASE WHEN wait_time - previous_wait_time > 0 THEN '+' ELSE '' END
                || printf('%.1f mins', (wait_time - previous_wait_time) / 60.0)
        END
    FROM day_kpis
    WHERE kpi_date = (SELECT MAX(kpi_date) FROM recent_days)

    UNION ALL

    SELECT
        3,
        'Excess Wait Time',
        CASE
            WHEN excess_wait_time IS NULL THEN 'N/A mins'
            ELSE printf('%.1f mins', excess_wait_time / 60.0)
        END,
        CASE
            WHEN excess_wait_time IS NULL OR previous_excess_wait_time IS NULL
              OR excess_wait_time_count != sample_count THEN 'Delay likely'
            ELSE
                CASE
                    WHEN excess_wait_time - previous_excess_wait_time > 0 THEN '+'
                    ELSE ''
                END
                || printf(
                    '%.1f mins',
                    (excess_wait_time - previous_excess_wait_time) / 60.0
                )
        END
    FROM day_kpis
    WHERE kpi_date = (SELECT MAX(kpi_date) FROM recent_days)
)
SELECT kpi_name, kpi_value, kpi_delta
FROM kpi_rows
ORDER BY position;
