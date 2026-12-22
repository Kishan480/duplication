using System.Collections.Generic;
using System.Linq;

namespace Demo
{
    public class SupplierService
    {
        public string Title() => "Supplier service";

        public List<string> Normalize(IEnumerable<string> names, int limit)
        {
            var result = new List<string>();
            var added = 0;
            foreach (var name in names)
            {
                if (string.IsNullOrWhiteSpace(name))
                {
                    continue;
                }
                var trimmed = name.Trim();
                if (trimmed.Length > 40)
                {
                    trimmed = trimmed.Substring(0, 40);
                }
                result.Add(trimmed.ToUpperInvariant());
                added++;
                if (added >= limit)
                {
                    break;
                }
            }
            return result;
        }
    }
}
