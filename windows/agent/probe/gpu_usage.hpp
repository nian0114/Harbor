#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <string>

namespace probe {
struct GPUUsage {
    // Rows: system, probe, Agent. Columns: 3D, video encode, other.
    using Values = std::array<std::array<double,3>,3>;
    std::map<std::wstring,std::array<double,3>> engines;

    void add(const std::wstring& instance,double value,unsigned probe,unsigned agent) {
        auto luid=instance.find(L"_luid_");
        if (!instance.starts_with(L"pid_") || luid==std::wstring::npos || luid<=4 ||
            instance.find(L"_engtype_",luid)==std::wstring::npos ||
            !std::isfinite(value) || value<0) return;
        auto pid=instance.substr(4,luid-4);
        auto& totals=engines.try_emplace(instance.substr(luid),std::array<double,3>{-1,-1,-1}).first->second;
        auto increment=[&](double& total) { total=std::max(0.0,total)+value; };
        increment(totals[0]);
        if (pid==std::to_wstring(probe)) increment(totals[1]);
        if (agent && pid==std::to_wstring(agent)) increment(totals[2]);
    }

    Values busiest() const {
        Values result{};
        for (auto& row:result) row.fill(-1);
        for (const auto& [name,totals]:engines) {
            const int column=name.ends_with(L"_engtype_3D") ? 0 :
                name.ends_with(L"_engtype_VideoEncode") ? 1 : 2;
            for (int row=0;row<3;++row)
                result[row][column]=std::min(100.0,std::max(result[row][column],totals[row]));
        }
        return result;
    }
};
}
