/*
Returns a table with the three KPIs over days:
kpi_name TEXT - name of KPI
kpi TEXT - value of KPI
delta TEXT - change in KPI
*/

WITH fby AS (
    SELECT 
        device_query_time,
        time_to_station,
        LAG(time_to_station) OVER (PARTITION BY device_query_time ORDER BY time_to_station) AS prev_tts
    FROM arrivals
    WHERE station = "FBY"
    AND NOT COALESCE(direction, "N/A") = "inbound"
),

aggregated AS (
    SELECT
        CASE 
            WHEN COUNT(*) = 1 THEN NULL 
            ELSE ROUND(SUM(COALESCE(time_to_station-prev_tts, 0)) / (COUNT(*)-1), 1) 
        END AS headway,

        CASE 
            WHEN COUNT(*) = 1 THEN NULL 
            ELSE ROUND(SUM(COALESCE((time_to_station-prev_tts) * (time_to_station-prev_tts), 0)) / (2*(SUM(COALESCE(time_to_station-prev_tts, 0)))), 1)
        END AS wait_time,

        device_query_time
    
    FROM fby
    GROUP BY device_query_time
),

aggregated_date AS (
    SELECT 
        AVG(headway),
        AVG(wait_time),
        DATE(device_query_time) AS kpi_date
    FROM kpis
    GROUP BY DATE(device_query_time)
    ORDER BY DATE(device_query_time) DESC
    LIMIT 5
)

aggregated_with_delta AS (
    SELECT
        headway,
        wait_time,
        MAX(wait_time - headway*1.0/2, 0) AS ewt,
        AVG(headway) OVER (ORDER BY device_query_time ROWS BETWEEN 4 PRECEDING AND CURRENT ROW) AS avg_headway,
        AVG(wait_time) OVER (ORDER BY device_query_time ROWS BETWEEN 4 PRECEDING AND CURRENT ROW) AS avg_wait_time,
        AVG(MAX(wait_time - headway*1.0/2, 0)) OVER (ORDER BY device_query_time ROWS BETWEEN 4 PRECEDING AND CURRENT ROW) AS avg_ewt
    FROM aggregated_date
)

SELECT
    "Avg. Headway" AS kpi_name,
    '' || ROUND(headway*1.0/60, 1) || 'minutes' AS kpi,
    CASE WHEN headway - avg_headway > 0 THEN '+' || ROUND((headway - avg_headway)*1.0/60, 1) || 'minutes' 
        ELSE '' || ROUND((headway - avg_headway)*1.0/60, 1) || 'minutes' 
    END AS delta

FROM aggregated_with_delta
WHERE avg_wait_time IS NOT NULL
OR avg_headway IS NOT NULL -- the previous 4 entries will have NULL here

UNION 

SELECT
    "Avg. Wait Time" AS kpi_name,
    '' || ROUND(wait_time*1.0/60, 1) || 'minutes' AS kpi,
    CASE WHEN wait_time - avg_wait_time > 0 THEN '+' || ROUND((wait_time - avg_wait_time)*1.0/60, 1) || 'minutes' 
        ELSE '' || ROUND((wait_time - avg_wait_time)*1.0/60, 1) || 'minutes' 
    END AS delta

FROM aggregated_with_delta
WHERE avg_wait_time IS NOT NULL
OR avg_headway IS NOT NULL

UNION

SELECT
    "Excess Wait Time" AS kpi_name,
    '' || ROUND(ewt*1.0/60, 1) || 'minutes' AS kpi,
    CASE WHEN ewt - avg_ewt > 0 THEN '+' || ROUND((ewt - avg_ewt)*1.0/60, 1) || 'minutes' 
        ELSE '' || ROUND((ewt - avg_ewt)*1.0/60, 1) || 'minutes' 
    END AS delta

FROM aggregated_with_delta
WHERE avg_wait_time IS NOT NULL
OR avg_headway IS NOT NULL -- the previous 4 entries will have NULL here
;