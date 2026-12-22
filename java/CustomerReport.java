package demo;

import java.util.ArrayList;
import java.util.List;

public class CustomerReport {
    public String title() {
        return "Customer report";
    }

    public List<String> build(List<String> names, int limit) {
        List<String> result = new ArrayList<>();
        int added = 0;
        for (String name : names) {
            if (name == null || name.isBlank()) {
                continue;
            }
            String trimmed = name.trim();
            if (trimmed.length() > 40) {
                trimmed = trimmed.substring(0, 40);
            }
            result.add(trimmed.toUpperCase());
            added++;
            if (added >= limit) {
                break;
            }
        }
        return result;
    }
}
