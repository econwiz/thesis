# define_treatment.R

library(dplyr)
library(readr)
library(arrow)

THRESH    <- 0.5
LAST_YEAR <- 2024

# ---- 1. Inputs -------------------------------------------------------------
crossers <- read_csv("output/tables/dp_crosser_classification_threshold_0.5.csv",
                     show_col_types = FALSE)

dp <- read_parquet("data/intermediate/dp_utility_year.parquet")


own <- read_parquet("data/intermediate/ownership_utility_year.parquet")
full_form <- own %>% filter(!short_form) %>% distinct(year, utility_id)

ca <- read_csv("data/handcoded/ca_tou_dates.csv", show_col_types = FALSE) %>%
  select(id, treatment_year) %>%
  rename(first_ca_high = treatment_year,
         utility_id = id)
# ---- 2. Utility-level status for everyone ----------------------------------

utility_status <- dp %>%
  semi_join(full_form, by = c("year", "utility_id")) %>%
  mutate(
    high_tou = tou_res %in% TRUE & coalesce(enroll_share >= THRESH, FALSE), 
    high_any = coalesce(enroll_share >= THRESH, FALSE)) %>%
  group_by(utility_id) %>%
  arrange(year, .by_group = TRUE) %>%
  summarise(
    ownership         = last(ownership),
    ownership_changes = n_distinct(ownership) > 1,
    ever_above        = any(high_tou),
    above_first       = first(high_tou),   
    ever_any_dynamic  = any(high_any),   
    .groups = "drop"
  )

crossers <- crossers %>%
  mutate(
    keep_reason = 
      case_when(
        class == "flag_driven" ~ "drop: flag_driven / already above",
        class == "reverts" ~ "drop: reverts",
        first_high >= LAST_YEAR                ~ "drop: crosses in final year",
        TRUE                                   ~ "keep"
      ),
    treated = keep_reason == "keep"
  )

treatment %>% count(treated)
treatment <- utility_status %>%
  left_join(crossers %>% select(utility_id, first_high, class, keep_reason, treated),
            by = "utility_id") %>%
  left_join(ca, by = "utility_id") %>% 
  mutate( 
    ca_override = !is.na(first_ca_high),
    first_high = coalesce(first_ca_high, first_high),
    crosser = !is.na(first_high),
    crosser_class = case_when(
      ca_override ~ "ca_handcoded",
      crosser ~ class,
      above_first ~ "already_above",
      TRUE ~ "never crosses"
    ),
    treated = coalesce(treated, FALSE) | ca_override,
    crosser = !is.na(first_high),
    treated = coalesce(treated, FALSE),
    exclude_from_control = (ever_above | ever_any_dynamic)  & !treated,
    keep_reason = 
      case_when(
        ca_override ~ "ca_handcoded",
        !is.na(keep_reason) ~ keep_reason,
        above_first         ~ "exclude: already above",
        ever_any_dynamic    ~ "exclude: non-TOU dynamic >= 0.5", 
        TRUE ~ "control"
      )
  ) %>%
  select(utility_id, ownership, crosser, first_high, crosser_class,
         treated, exclude_from_control, keep_reason)

    
treatment %>% count(keep_reason)

stopifnot(
  !anyDuplicated(treatment$utility_id),
  sum(treatment$treated) == 27,                     
  all(!treatment$treated | !is.na(treatment$first_high)),
  !any(treatment$treated & treatment$exclude_from_control),
  # every treated utility is a crosser; never-crossers are never treated
  all(treatment$crosser_class[treatment$treated] != "never crosses")
)


print(count(treatment, crosser_class, treated))
print(count(filter(treatment, treated), ownership))
print(count(filter(treatment, crosser), keep_reason))

write_parquet(treatment, "data/intermediate/treatment_utility.parquet")



  