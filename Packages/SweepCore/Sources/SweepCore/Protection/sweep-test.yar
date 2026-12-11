// Sweep's own rule. It matches only the EICAR anti-malware test string, which is harmless by design and exists
// so a scanner can be shown to work without real malware anywhere near the Mac.
rule Sweep_EICAR_Test_File : test
{
    meta:
        description = "The EICAR test string: not malware, used to prove Malware Check works"
    strings:
        $eicar = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
    condition:
        $eicar at 0
}
