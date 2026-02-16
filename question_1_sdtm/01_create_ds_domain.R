cat("==== 01_create_ds_domain.R START ====\n")
cat("Timestamp: ", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n\n")

# load packages 
suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(stringr)
  library(admiral)
  library(sdtm.oak)
  library(pharmaverseraw)
  library(pharmaversesdtm)
})

# Read Data
ds_raw <- pharmaverseraw::ds_raw %>% convert_blanks_to_na() 
dm <- pharmaversesdtm::dm %>% convert_blanks_to_na()

# Read CT Specification 
# A modified version will be used with following reasons: 

# Some sponsor-specific visit values (e.g., "Unscheduled x.x", spelling variants like
# "Ambul Ecg Removal") were not present in the provided study_ct$collected_value, causing
# assign_ct() to generate unmapped term messages. To ensure an error-free and
# reproducible SDTM mapping per the programming requirement, the study_ct file
# was extended in excel to include these sponsor-defined values while
# preserving the original controlled terminology structure. This avoids ad hoc
# recoding in the SDTM layer and keeps mapping logic aligned with CT-driven design.

study_ct <- read.csv("question_1_sdtm/datasets/sdtm_ct_modified.csv", stringsAsFactors = FALSE)

# Base with inputs
ds_base <- ds_raw %>%

#1. Generate oak id
  generate_oak_id_vars(
    pat_var = "PATNUM", 
    raw_src = "ds_raw") %>%
  mutate(
    # Topic input (aCRF: OTHERSP first)
    DSTERM_IN = if_else(!is.na(OTHERSP) & OTHERSP != "", OTHERSP, IT.DSTERM),
    
    # Grouping qualifier input (aCRF)
    DSCAT_IN  = case_when(
      !is.na(OTHERSP) & OTHERSP != "" ~ "OTHER EVENT",
      IT.DSDECOD == "Randomized"      ~ "PROTOCOL MILESTONE",
      TRUE                            ~ "DISPOSITION EVENT"
    ),
    
    # Coded term input 
    # (I have normalized IT.DSDECOD to match CT by modifying the study_ct)
    DSDECOD_IN = IT.DSDECOD,
    
    # Visit input 
    # (I have fixed VISIT/VISITNUM CT coverage by modifying the study_ct)
    VISIT_IN = INSTANCE
  ) 

# 2. Map Topic: DSTERM
dsterm <- assign_no_ct(
  raw_dat = ds_base,
  raw_var = "DSTERM_IN",
  tgt_var = "DSTERM",
  id_vars = oak_id_vars()
)

# 3. Map Grouping Qualifier: DSCAT
dscat <- assign_no_ct(
  raw_dat = ds_base,
  raw_var = "DSCAT_IN",
  tgt_var = "DSCAT",
  id_vars = oak_id_vars()
)

# 4. Map Synonym Qualifier DSDECOD (coded term) 
dsdecod_ct <- ds_base %>%
  filter((is.na(OTHERSP) | OTHERSP == "") & IT.DSDECOD != "Randomized") %>%
  assign_ct(
    raw_dat = .,
    raw_var = "DSDECOD_IN",
    tgt_var = "DSDECOD",
    ct_spec = study_ct,
    ct_clst = "C66727",
    id_vars = oak_id_vars()
  )

# Fallback route (OTHERSP or Randomized) -> no CT
dsdecod_fb <- ds_base %>%
  filter((!is.na(OTHERSP) & OTHERSP != "") | IT.DSDECOD == "Randomized") %>%
  mutate(
    DSDECOD_FB = case_when(
      IT.DSDECOD == "Randomized" ~ "RANDOMIZED",
      TRUE ~ toupper(OTHERSP)
    )
  ) %>%
  assign_no_ct(
    raw_dat = .,
    raw_var = "DSDECOD_FB",
    tgt_var = "DSDECOD",
    id_vars = oak_id_vars()
  )

dsdecod <- bind_rows(dsdecod_ct, dsdecod_fb)

# 5. Identifiers (no mapping) 
id_core <- ds_base %>%
  distinct(across(all_of(oak_id_vars())), STUDY, PATNUM) %>%
  mutate(
    STUDYID = STUDY,
    DOMAIN  = "DS",
    USUBJID = paste0("01-", PATNUM)
  ) %>%
  select(all_of(oak_id_vars()), STUDYID, DOMAIN, USUBJID)

# 6. Map Timing Variables 

# VISIT & VISITNUM
visit <- assign_ct(
  raw_dat = ds_base,
  raw_var = "VISIT_IN",
  tgt_var = "VISIT",
  ct_spec = study_ct,
  ct_clst = "VISIT",
  id_vars = oak_id_vars()
)

visitnum <- assign_ct(
  raw_dat = ds_base,
  raw_var = "VISIT_IN",
  tgt_var = "VISITNUM",
  ct_spec = study_ct,
  ct_clst = "VISITNUM",
  id_vars = oak_id_vars()
) %>%
  mutate(VISITNUM = as.numeric(VISITNUM))

# DSSTDTC - Start Date/Time of Disposition Event
# aCRF rule: Map IT.DSSDAT -> DSSTDTC in ISO8601 (but I only found DSSTDAT)
dsstdtc <- assign_datetime(
  raw_dat = ds_base,
  raw_var = "IT.DSSTDAT",
  tgt_var = "DSSTDTC",
  raw_fmt = c("m-d-y"),
  id_vars = oak_id_vars()
)

# DSDTC - Date/Time of Collection
# aCRF rule: Map DSDTCOL & DSTMCOL -> DSDTC in ISO8601
# DSDTC (Date/Time of Collection) from DSDTCOL + DSTMCOL
dsdtc <- assign_datetime(
  tgt_var  = "DSDTC",
  raw_dat  = ds_base,
  raw_var  = c("DSDTCOL", "DSTMCOL"),
  raw_fmt  = c("m-d-y", "H:M"),      
  id_vars  = oak_id_vars()
  )

# 7. Assemble DS + derive DSSEQ and DSSTDY
ds <- id_core %>%
  left_join(dsterm,   by = oak_id_vars()) %>%
  left_join(dscat,    by = oak_id_vars()) %>%
  left_join(dsdecod,  by = oak_id_vars()) %>%
  left_join(visit,    by = oak_id_vars()) %>%
  left_join(visitnum, by = oak_id_vars()) %>%
  left_join(dsstdtc,  by = oak_id_vars()) %>%
  left_join(dsdtc,    by = oak_id_vars()) %>%
  derive_seq(
    tgt_var  = "DSSEQ",
    rec_vars = c("USUBJID", "DSTERM", "DSDECOD", "DSSTDTC", "DSDTC")
  ) %>%
  derive_study_day(
    sdtm_in       = .,
    dm_domain     = dm,
    tgdt          = "DSSTDTC",
    refdt         = "RFXSTDTC",
    study_day_var = "DSSTDY"
  )

# 8. final ds
ds_final <- ds %>%
  select(
    STUDYID, DOMAIN, USUBJID, DSSEQ,
    DSTERM, DSDECOD, DSCAT,
    VISITNUM, VISIT,
    DSDTC, DSSTDTC, DSSTDY
  )

# 9. Export ds
write.csv(ds_final,
          file = "question_1_sdtm/outputs/sdtm.ds.csv",
          row.names = FALSE)
saveRDS(ds_final, file = "question_1_sdtm/outputs/sdtm.ds.rds")
cat("Wrote outputs:\n")
cat(" - question_1_sdtm/outputs/sdtm.ds.csv\n")
cat(" - question_1_sdtm/outputs/sdtm.ds.rds\n\n")

cat("==== create_ds_domain.R COMPLETED SUCCESSFULLY ====\n")