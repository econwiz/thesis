library(readr)

SDGE <- 16609
SMUD <- 16534
PGE <- 14328
SCE <- 17609 

utilities <- c(SMUD, SDGE, PGE, SCE)
names(utilities) <- c(SMUD, SDGE, PGE, SCE)

date_crossed <- setNames(vector("list", 5), c("name","id", "treatment_year", "source_url", "rule"))

date_crossed$name <- c("SMUD", "SDGE", "PGE", "SCE")
date_crossed$id <- utilities
date_crossed$treatment_year <- c(2019, 2020, 2022, 2022)
date_crossed$source <- c("CA.gov docket 19-OIR-01","SDGE rulemaking R.12-06-013",
                         "PGE Status of Advice Letter 6728E", "RESOLUTION NO. 21-10-020")
date_crossed$source_url <- c("file:///Users/aliabonanno/Downloads/TN241461_20220207T160920_SMUD%20Comments%20on%20Load%20Management%20Standard%20Regulatory%20Language%20.pdf", "https://www.sdge.com/sites/default/files/regulatory/R.12-06-013%20SDGE_Q1_2020_PRRR_5%201%202020%20FINAL%20small.pdf", 
                           "https://www.pge.com/tariffs/assets/pdf/adviceletter/ELEC_6728-E.pdf", "https://plma.memberclicks.net/2023-award-winners---thought---sce")
date_crossed$rule <- c(rep("completion", 4))

date_crossed <- data.frame(date_crossed)
write_csv(date_crossed, "data/handcoded/ca_tou_dates.csv")
