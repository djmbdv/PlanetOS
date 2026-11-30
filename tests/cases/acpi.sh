# F0 item 3 (docs/10 §4): ACPI discovery from firmware tables. The kernel
# finds the RSDP, walks the XSDT and reports what it can use: FADT ("FACP")
# for shutdown/reset, MADT ("APIC") for LAPIC/IOAPIC/ISO, HPET, and MCFG on a
# q35 machine. The parser runs before Vmm.init unmaps page 0, because the EBDA
# pointer lives at 0x40E.
