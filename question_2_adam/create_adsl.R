cat("==== create_adsl.R START ====\n")
cat("Timestamp:", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n\n")

# packages set up 
suppressPackageStartupMessages({
  library(dplyr)
  library(stringr)
  library(admiral)
  library(pharmaversesdtm)
})

# Read in Data (dm is the central data)
adsl = pharmaversesdtm::dm |>
  convert_blanks_to_na() |>
  select(-DOMAIN)

# Read in other input data
vs <- pharmaversesdtm::vs
ex <- pharmaversesdtm::ex
ds <- pharmaversesdtm::ds
ae <- pharmaversesdtm::ae

vs <- convert_blanks_to_na(vs)
ex <- convert_blanks_to_na(ex)
ds <- convert_blanks_to_na(ds)
ae <- convert_blanks_to_na(ae)

# ----------------------------------------------------------------
# Derive RFICDTC (Date/Time of Informed Consent)
#
# NOTE:
# The example pharmaverse SDTM DM dataset does not contain populated RFICDTC values, 
# and the DS domain does not include an explicit "INFORMED CONSENT" disposition record.
#
# Therefore, as a pragmatic proxy for subject-level study entry,
# I derived RFICDTC as the earliest observed study date across
# VS (vitals), DS (disposition), and EX (exposure).
#
# This provides a reasonable baseline anchor date in the absence
# of a true informed consent record.


# Earliest VS date
vs_first <- vs %>%
  derive_vars_dt(dtc = VSDTC, new_vars_prefix = "VS") %>%
  filter(!is.na(VSDT)) %>%
  group_by(STUDYID, USUBJID) %>%
  summarise(VS_FIRSTDT = min(VSDT), .groups = "drop")

# Earliest DS date
ds_first <- ds %>%
  derive_vars_dt(dtc = DSSTDTC, new_vars_prefix = "DSS") %>%
  filter(!is.na(DSSDT)) %>%
  group_by(STUDYID, USUBJID) %>%
  summarise(DS_FIRSTDT = min(DSSDT), .groups = "drop")

# Earliest EX start date
ex_first <- ex %>%
  derive_vars_dt(dtc = EXSTDTC, new_vars_prefix = "EXST") %>%
  filter(!is.na(EXSTDT)) %>%
  group_by(STUDYID, USUBJID) %>%
  summarise(EX_FIRSTDT = min(EXSTDT), .groups = "drop")

# Merge candidates and assign earliest as RFICDTC if missing
adsl <- adsl %>%
  left_join(vs_first, by = c("STUDYID", "USUBJID")) %>%
  left_join(ds_first, by = c("STUDYID", "USUBJID")) %>%
  left_join(ex_first, by = c("STUDYID", "USUBJID")) %>%
  mutate(
    RFICDT_proxy = pmin(VS_FIRSTDT, DS_FIRSTDT, EX_FIRSTDT, na.rm = TRUE),
    RFICDTC = if_else(
      is.na(RFICDTC) & is.finite(as.numeric(RFICDT_proxy)),
      format(RFICDT_proxy, "%Y-%m-%d"),
      RFICDTC
    )
  ) %>%
  select(-VS_FIRSTDT, -DS_FIRSTDT, -EX_FIRSTDT, -RFICDT_proxy)

# ----------------------------------------------------------------
# Derive AGEGR9 & AGEGR9N from adsl 
adsl <- adsl |> 
  mutate(
    AGEGR9 = case_when(
      is.na(AGE) ~ NA_character_,
      AGE < 18 ~ "<18",
      AGE <= 50 ~ "18 - 50",
      AGE > 50 ~ ">50"
    ),
    AGEGR9N = case_when(
      is.na(AGE) ~ NA_integer_,
      AGE < 18 ~ 1L,
      AGE <= 50 ~ 2L,
      AGE > 50 ~ 3L
    )
  ) |>
  # Derive ITTFL 
  # ITTFL: randomized subjects only; Screen Failure -> N
  # A screen failure patient is generally not considered part of the Intent-to-Treat (ITT) population. 
  # The ITT population consists of patients who were randomized into the study, 
  # whereas screen failures occur before randomization and enrollment, 
  # because the patient did not meet the eligibility criteria
  mutate(
    ITTFL = case_when(
      is.na(ARM) | ARM == ""        ~ "N",
      ARM == "Screen Failure"       ~ "N",
      TRUE                          ~ "Y"
    )
  )

# ----------------------------------------------------------------
# Derive TRTSDTM/TRTSTMF(Datetime) from ex
# (first exposure observation start date/time of trt) 
ex_ext <- ex |>
  derive_vars_dtm(
    dtc = EXSTDTC,
    new_vars_prefix = "EXST",
    highest_imputation = "h",     # impute 00 up to hours 
    time_imputation = "first",    # impute missing time to 00:00:00
    ignore_seconds_flag = TRUE    # seconds-only missing -> no flag
  ) |>
  # for LSTAVLDT's candidate date 4: treatment complete
  derive_vars_dtm(
    dtc = EXENDTC,
    new_vars_prefix = "EXEN",
    ignore_seconds_flag = TRUE
  )

# merge to adsl 
adsl <- adsl |>
  derive_vars_merged(
    dataset_add = ex_ext,
    filter_add = (EXDOSE > 0 |
                    (EXDOSE == 0 & 
                       str_detect(toupper(EXTRT), "PLACEBO"))) &
      !is.na(EXSTDTM),
    new_vars = exprs(
      TRTSDTM = EXSTDTM,
      TRTSTMF = EXSTTMF
    ),
    order = exprs(EXSTDTM, EXSEQ),
    mode = "first",
    by_vars = get_admiral_option("subject_keys")
  )

# merge LAST valid-dose exposure end datetime into ADSL as TRTEDTM (needed for LSTAVLDT)
adsl <- adsl |>
  derive_vars_merged(
    dataset_add = ex_ext,
    filter_add = (EXDOSE > 0 |
                    (EXDOSE == 0 & 
                       str_detect(toupper(EXTRT), "PLACEBO"))) &
      !is.na(EXENDTM),
    new_vars = exprs(TRTEDTM = EXENDTM),
    order = exprs(EXENDTM, EXSEQ),
    mode = "last",
    by_vars = get_admiral_option("subject_keys")
  )

# ----------------------------------------------------------------
# Derive LSTAVLDT (Date) from adsl & ex,vs, ae, ds
# (last known alive date) 

# Derive candidate dates 
## 1. Vitals complete
vs_last <- vs |>
  derive_vars_dt(
    dtc = VSDTC,
    new_vars_prefix = "VS"
  ) |> 
  filter(
    !is.na(VSDT), 
    !(is.na(VSSTRESN) & is.na(VSSTRESC)) # valid vs result
  ) |>
  group_by(!!!get_admiral_option("subject_keys")) |>
  summarise(VS_LASTDT = max(VSDT), .groups = "drop")

## 2. AE onset complete
ae_last <- ae |>
  derive_vars_dt(
    dtc = AESTDTC,
    new_vars_prefix = "AES"
  ) |>
  filter(!is.na(AESDT)) |>
  group_by(!!!get_admiral_option("subject_keys")) |>
  summarise(AE_LASTDT = max(AESDT), .groups = "drop")

## 3. disposition complete
ds_last <- ds |>
  derive_vars_dt(
    dtc = DSSTDTC,
    new_vars_prefix = "DSS"
  ) |>
  filter(!is.na(DSSDT)) |>
  group_by(!!!get_admiral_option("subject_keys")) |>
  summarise(DS_LASTDT = max(DSSDT), .groups = "drop")

# Merge candidate dates and compute LSTAVLDT
by_keys <- c("STUDYID", "USUBJID")

adsl <- adsl |>
  left_join(vs_last, by = by_keys) |>
  left_join(ae_last, by = by_keys) |>
  left_join(ds_last, by = by_keys) |>
  mutate(
    ## 4. treatment complete
    TRT_LASTDT = as.Date(TRTEDTM),
    
    LSTAVLDT_NUM = pmax(
      as.numeric(VS_LASTDT),
      as.numeric(AE_LASTDT),
      as.numeric(DS_LASTDT),
      as.numeric(TRT_LASTDT),
      na.rm = TRUE
    ),
    
    LSTAVLDT = if_else(
      is.finite(LSTAVLDT_NUM),
      as.Date(LSTAVLDT_NUM, origin = "1970-01-01"),
      as.Date(NA)
    )
  ) |>
  select(-VS_LASTDT, -AE_LASTDT, -DS_LASTDT, -TRT_LASTDT, -LSTAVLDT_NUM)
cat("ADSL created in memory.\n")
cat("Dimensions: ", paste(dim(adsl), collapse = " x "), "\n")
cat("Columns: ", ncol(adsl), "\n\n")

# ----------------------------------------------------------------
# Write final ADSL dataset
dir.create("question_2_adam/outputs", showWarnings = FALSE)
write.csv(adsl,
          file = "question_2_adam/outputs/adsl.csv",
          row.names = FALSE)

saveRDS(adsl, file = "question_2_adam/outputs/adsl.rds")
cat("Wrote outputs:\n")
cat(" - question_2_adam/outputs/adsl.csv\n")
cat(" - question_2_adam/outputs/adsl.rds\n\n")

cat("==== create_adsl.R COMPLETED SUCCESSFULLY ====\n")

