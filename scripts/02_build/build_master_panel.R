library(dplyr)
library(readr)
library(arrow)
library(tidyr)
library(tidyverse)

OUT_DIR   <- "data/intermediate"
YEARS     <- 2015:2024

ownership_panel <- "data/intermediate/ownership_utility_year.parquet"
dp_panel <- "data/intermediate/dp_hazard_sample.parquet"
acs_county_2019 <- "data/intermediate/acs_county_2019.parquet"
temp_precip <- "data/intermediate/temperature_precip_county_year.parquet"


dp_panel_read <- read_parquet(dp_panel)
own_panel <- read_parquet(ownership_panel)
#merged sales and ownership panel
panel_sales_own <- read_parquet(file.path(OUT_DIR, "panel_sales_ownership.parquet")) 


#step 1: assign each utility to a county, based on county fips and using the
#EIA file given. 
#Then temp can be assigned to the counties using the weighting
#script 

#terriotymap

eia_service_terr <- read_csv("data/raw/pudl/core_eia861__yearly_service_territory.csv")

eia_serv_clean <- eia_service_terr %>%
  rename(utility_id = utility_id_eia,
         utility_name = utility_name_eia,
         county_fips = county_id_fips) %>%
  mutate(short_form = short_form %in% c("True","true", TRUE),
         report_year = as.integer(str_sub(report_date, 0,4)),
         county_fips = str_pad(as.integer(county_fips), width = 5, side = "left", pad = "0")) %>% 
  rename(year = report_year) %>%
  filter(year %in% YEARS,
         !state %in% c("AK", "HI"),
         !is.na(county_fips)) %>%
  distinct(utility_id, year, state, county_fips, .keep_all = TRUE) %>%
  select(-data_maturity, -report_date)

acs <- read_parquet(acs_county_2019) %>%
  rename(county_fips = GEOID,
         county = NAME) %>%
  select(-county)

eia_county_weight <- eia_serv_clean %>% 
  left_join(acs, by = c("county_fips")) %>%
  group_by(utility_id, year, state) %>%
  mutate(county_weight = popE / sum(popE, na.rm = TRUE)) %>% 
  ungroup() %>%
  select(-short_form)

temp_precip_read <- read_parquet(temp_precip)

eia_ownership_temp <- panel_sales_own %>%
  filter(res_customers > 0, !state %in% c("AK", "HI")) %>%
  left_join(eia_county_weight) %>%
  left_join(temp_precip_read, by = c("county_fips", "year")) %>% 
  filter(!is.na(county_weight))

tavg_names = c("tavg_bin_neg_inf", "tavg_bin_m5_0", "tavg_bin_0_5", "tavg_bin_5_10",
               "tavg_bin_10_15", "tavg_bin_15_20", "tavg_bin_20_25", "tavg_bin_25_30", "tavg_bin_pos_inf")
tmax_names = c("tmax_bin_neg_inf", "tmax_bin_5_10", "tmax_bin_10_15", "tmax_bin_15_20",
                 "tmax_bin_20_25", "tmax_bin_25_30", "tmax_bin_30_35", "tmax_bin_35_40", "tmax_bin_pos_inf")
acs_names <- colnames(acs %>% select(ends_with("share"), pov_150))

utility_weather_panel <- eia_ownership_temp %>%
  group_by(utility_id, year, state) %>% 
  filter(!is.na(county_fips)) %>%
  summarise(
    across(
      .cols = all_of(c(tavg_names, tmax_names, acs_names)),
      .fns   = ~ weighted.mean(.x, w = county_weight, na.rm = TRUE),
      .names = "weighted_{.col}"
    ),
    weighted_precip = weighted.mean(prcp_total_mm, w = county_weight, na.rm = TRUE),
    n_counties      = n(),
    .groups = "drop"
  )

eia_own_dp <- panel_sales_own %>%
  left_join(utility_weather_panel) %>%
  left_join(dp_panel_read %>%
              select(-res_customers, -ownership_raw, -short_form, -utility_name, -tva_distributor), by = c("year", "utility_id")) %>%
  filter(!state %in% c("AK", "HI")) %>% 
  filter(res_customers > 0) %>%
  select(-"NA_real_")


fix_poverty <- eia_own_dp %>%
  group_by(utility_id, state) %>%
  summarize(across(
    .cols = all_of(paste0("weighted_", acs_names)),
    .fns   = ~ mean(.x, na.rm = TRUE),
    .names = "avg_{.col}"
  )) %>%
  ungroup()

eia_own_dp_after <- eia_own_dp %>%
  left_join(fix_poverty, by = c("utility_id", "state"))

treatment <- read_parquet(file.path(OUT_DIR, "treatment_utility.parquet"))

master_panel <- eia_own_dp_after %>%
  left_join(treatment %>% select(-ownership), by = "utility_id") %>% 
  select(-ownership.y, -ownership_sales) %>%
  rename(ownership = ownership.x) %>%
  mutate(D = treated & year >= first_high,
         event_time = if_else(treated, year - first_high, NA_real_),
         hot_days = weighted_tavg_bin_25_30 + weighted_tavg_bin_pos_inf,
         very_hot_days = weighted_tmax_bin_35_40 + weighted_tmax_bin_pos_inf,
         log_kwh = log(kwh_per_customer),
         
         pov150_fixed        = avg_weighted_pov_150,
         old_housing_fixed   = avg_weighted_old_housing_share,
         electric_heat_fixed = avg_weighted_electric_heat_share,
         renter_fixed        = avg_weighted_renter_share,
         
         ok_temp    = !is.na(weighted_tavg_bin_15_20),
         ok_poverty = !is.na(pov150_fixed),
         ok_kwh     = between(kwh_per_customer, 1000, 40000),
         
         # data quality: usable row
         in_sample  = ok_temp & ok_poverty & ok_kwh, 
         
         ) %>%
  group_by(utility_id, state) %>%
  mutate(med_res_customers = median(res_customers, na.rm = TRUE)) %>%
  ungroup() %>%
  mutate(
    ok_cus = med_res_customers >= 100,
    in_sample = in_sample & ok_cus,
    # estimation sample: usable AND a valid treated or control unit
    est_sample = in_sample & !exclude_from_control)

stopifnot(
  sum(master_panel$in_sample)  == 15825,
  sum(master_panel$est_sample) == 15526,
  sum(master_panel$D & master_panel$est_sample) == 136,
  all(!master_panel$est_sample | master_panel$in_sample),
  !anyNA(master_panel$exclude_from_control)
)

tavg_bins <- grep("^weighted_tavg_bin", names(master_panel), value = TRUE)
day_sum   <- rowSums(master_panel[tavg_bins])
stopifnot(
  all(is.na(day_sum) | abs(day_sum - ifelse(master_panel$year %% 4 == 0, 366, 365)) < 0.01),
  all(master_panel$hot_days <= day_sum, na.rm = TRUE),
  all(is.finite(master_panel$log_kwh)),
  sum(master_panel$D, na.rm = TRUE) == 138
)

stopifnot(nrow(eia_own_dp_after) == nrow(eia_own_dp))

nrow(eia_own_dp)

master_panel <- write_parquet(master_panel, file.path(OUT_DIR, "master_county_temp_panel.parquet"))
