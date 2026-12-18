
- 準備整合測試 (test/Cpu.cpp)，含 jal 不會 mispredict
- 實測 D_cache 的 addr 在 miss 途中改變會不會污染
- 兩個疑似 bug 做最小重現：jal forwarding、連續 branch
- ...
