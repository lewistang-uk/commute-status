import streamlit as st
import requests
import os
from dotenv import load_dotenv
from datetime import datetime, timezone
from pathlib import Path
import sqlite3

# get API key if needed
load_dotenv()
API_KEY = os.getenv("API_KEY")
if API_KEY is None:
    API_KEY = st.secrets["API_KEY"]

# get database location
ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"
QUERIES = ROOT / "queries"

# check if weekday morning
now = datetime.now(timezone.utc)
is_weekday_morning = True if (now.weekday() <= 4 and 6 <= now.hour < 10) else False

@st.cache_data(ttl=60)
def get_line_status(line_id):
    url = f"https://api.tfl.gov.uk/Line/{line_id}/Status"
    params = {"app_key": API_KEY}
    r = requests.get(url, params=params)
    r.raise_for_status()
    return r.json()

@st.cache_data(ttl=20)
def find_arrivals(ids, stopPointId, direction=""):
    url=f"https://api.tfl.gov.uk/Line/{ids}/Arrivals/{stopPointId}?direction={direction}"
    params = {"app_key": API_KEY}
    r = requests.get(url, params=params)
    r.raise_for_status()
    return r.json()

status = get_line_status("district")[0]["lineStatuses"][0]["statusSeverityDescription"]

# if no trains exist
next_train = "No Train Showing"
destination = "District Line"
train_no = "000" # out of service

for train in find_arrivals("district", "940GZZLUSFS", direction="outbound"):
    dt = datetime.strptime(train["expectedArrival"], r"%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    now = datetime.now(timezone.utc)
    difference_seconds = int((dt-now).total_seconds())
    if difference_seconds < 60:
        continue
    else:
        next_train = difference_seconds//60
        destination = train["towards"]
        train_no = train["vehicleId"]
        break

# check if a train is direct
direct = False
@st.cache_data(ttl=300)
def find_indirect_trains():
    with sqlite3.connect(DATA / "tfl_train_data.db") as conn:
        cursor = conn.cursor()
        cursor.execute("SELECT DISTINCT train_no FROM train_numbers WHERE station='HSK'")
        indirect_trains = [row[0] for row in cursor.fetchall()]
        indirect_trains.append("000")
        return indirect_trains
    
indirect_trains = find_indirect_trains()
if train_no not in indirect_trains and destination != "Earls Court": # some late night trains terminate at ECT
    direct = True

st.title("Southfields Station")

if is_weekday_morning:
    selection = st.selectbox("KPI period", ["Now", "Day"])
    query = (QUERIES / f"{selection.lower()}.sql").read_text(encoding="utf-8")

    @st.cache_data(ttl=120)
    def find_kpis(query):
        with sqlite3.connect(DATA / "tfl_train_data.db") as conn:
            return conn.execute(query).fetchall()

    kpis = {
        name: (value, delta)
        for name, value, delta in find_kpis(query)
    }
    avg_headway, headway_delta_mins = kpis["Avg. Headway"]
    avg_wait, wait_delta_mins = kpis["Avg. Wait Time"]
    ewt, ewt_delta = kpis["Excess Wait Time"]

else:
    avg_wait = "N/A"
    avg_headway = "N/A"
    ewt = "N/A"
    wait_delta_mins = None
    headway_delta_mins = None
    ewt_delta = None

# build KPI containers
col1, col2 = st.columns(2)

with col1:
    with st.container(border=True):
        st.metric(
            "🚆 Next Eastbound Train",
            f"{next_train} min{'' if next_train == 1 else 's'}" if type(next_train)==int else "No Train Showing",
        )

with col2:
    with st.container(border=True):
        st.metric(
            "📍 Shown Destination",
            destination,
            delta="Likely direct" if direct else None,
            delta_color="normal",
            delta_arrow="off",
        )

if is_weekday_morning:
    col3, col4, col5 = st.columns(3)
    with col3:
        with st.container(border=True):
            st.metric(
                "📏 Avg. Headway",
                avg_headway,
                delta=headway_delta_mins,
                delta_color="inverse",
            )

    with col4:
        with st.container(border=True):
            st.metric(
                "⏱️ Avg. Wait Time",
                avg_wait,
                delta=wait_delta_mins,
                delta_color="inverse",
            )

    with col5:
        with st.container(border=True):
            st.metric(
                "⌚ Excess Wait Time",
                ewt,
                delta=ewt_delta,
                delta_color="inverse",
            )

st.markdown(f"TFL status: District Line - {status}")
st.markdown("Headway and Wait Time estimates available 7am-11am on weekdays")

with st.sidebar:
    st.text("Powered by TfL Open Data")
    st.text("Contains OS data © Crown copyright and database rights 2016 and Geomni UK Map data © and database rights [2019]")