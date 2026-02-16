cat("==== 01_create_ae_summary_table.R START ====\n")
cat("Timestamp:", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n\n")

# load packages 
suppressPackageStartupMessages({
  library(dplyr)
  library(gtsummary)
  library(pharmaverseadam)
  library(Tplyr)
  library(gt)
})

# outputs folder
out_dir <- "question_3_tlg/outputs"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

# Load
adsl <- pharmaverseadam::adsl
adae <- pharmaverseadam::adae

## 1. Define Analysis Population 
# Safety population (denominators)
adsl_saf <- adsl %>%
  filter(SAFFL == "Y") 

# AE records to summarize
adae_teae <- adae %>%
  filter(
    SAFFL == "Y",        # keep safety subjects
    TRTEMFL == "Y"       # TEAE flag per the prompt
  )

## 2. Sort rows by descending frequency (SOC and PT)
# Order SOC by number of subjects with ≥1 TEAE in that SOC (overall)
soc_order <- adae_teae %>%
  distinct(USUBJID, AESOC) %>%
  count(AESOC, name = "n_subj") %>%
  arrange(desc(n_subj), AESOC) %>%
  pull(AESOC)

# Order PT by number of subjects with ≥1 TEAE in that PT (overall)
pt_order <- adae_teae %>%
  distinct(USUBJID, AEDECOD) %>%
  count(AEDECOD, name = "n_subj") %>%
  arrange(desc(n_subj), AEDECOD) %>%
  pull(AEDECOD)

adae_teae <- adae_teae %>%
  mutate(
    AESOC   = factor(AESOC, levels = soc_order),
    AEDECOD = factor(AEDECOD, levels = pt_order)
  )

## 3. Build summary table 
tbl_teae <- adae_teae %>%
  tbl_hierarchical(
    variables    = c(AESOC, AEDECOD),  # SOC then PT
    by           = TRT01A,             # treatment groups 
    id           = USUBJID,            # count subjects, not records
    denominator  = adsl_saf,           # denominators for % by arm
    overall_row  = TRUE,               # adds the top “Any …” row
    label = list(
      AESOC ~ "Primary System Organ Class",
      AEDECOD ~ "Reported Term for the Adverse Event",
      ..ard_hierarchical_overall.. ~ "Treatment-emergent AEs"
    )
  ) %>%
  # adds Total column (all subjects)
  add_overall(last = TRUE) %>%        
  bold_labels() 

## 4. Save as html
gtsave(
  as_gt(tbl_teae),
  filename = file.path(out_dir, "ae_summary_table.html.html")
)
cat("==== 01_create_ae_summary_table.R COMPLETED SUCCESSFULLY ====\n")


