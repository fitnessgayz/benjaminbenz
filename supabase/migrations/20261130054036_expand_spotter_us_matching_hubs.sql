-- Expand workout-partner signup across selected U.S. hubs and nearby cities.
-- Keep the training ZIP crosswalk independent from matching eligibility so city
-- club boards retain their existing boundaries. Discover continues to use distance.
create or replace function spotter_private.matching_zip_status(p_zip text) returns text
language sql stable set search_path = '' as $$
    select case
        when centroid.zip is null then 'invalid_zip'
        when centroid.zip in (
            '07712', -- Asbury Park, NJ (mapped to Tinton Falls)
            '80302', -- Boulder, CO (mapped to Lazy Acres)
            '86001' -- Flagstaff, AZ (mapped to Fort Valley)
        ) or location.city_id in (
            'us-place-0203000', -- Anchorage, AK
            'us-place-0423620', -- Flagstaff, AZ
            'us-place-0455000', -- Phoenix, AZ
            'us-place-0473000', -- Tempe, AZ
            'us-place-0477000', -- Tucson, AZ
            'us-place-0600562', -- Alameda, CA
            'us-place-0606000', -- Berkeley, CA
            'us-place-0606308', -- Beverly Hills, CA
            'us-place-0611964', -- Castro Valley, CA
            'us-place-0612048', -- Cathedral City, CA
            'us-place-0618100', -- Davis, CA
            'us-place-0643000', -- Long Beach, CA
            'us-place-0644000', -- Los Angeles, CA
            'us-place-0653000', -- Oakland, CA
            'us-place-0655254', -- Palm Springs, CA
            'us-place-0655282', -- Palo Alto, CA
            'us-place-0662000', -- Riverside, CA
            'us-place-0664000', -- Sacramento, CA
            'us-place-0666000', -- San Diego, CA
            'us-place-0667000', -- San Francisco, CA
            'us-place-0668000', -- San Jose, CA
            'us-place-0668084', -- San Leandro, CA
            'us-place-0670000', -- Santa Monica, CA
            'us-place-0684410', -- West Hollywood, CA
            'us-place-0807850', -- Boulder, CO
            'us-place-0820000', -- Denver, CO
            'us-place-0952000', -- New Haven, CT
            'us-place-1150000', -- Washington, DC
            'us-place-1060290', -- Rehoboth Beach, DE
            'us-place-1224000', -- Fort Lauderdale, FL
            'us-place-1225175', -- Gainesville, FL
            'us-place-1235000', -- Jacksonville, FL
            'us-place-1236550', -- Key West, FL
            'us-place-1239081', -- Lake Worth Beach, FL
            'us-place-1245000', -- Miami, FL
            'us-place-1245025', -- Miami Beach, FL
            'us-place-1250575', -- Oakland Park, FL
            'us-place-1253000', -- Orlando, FL
            'us-place-1263000', -- St. Petersburg, FL
            'us-place-1271000', -- Tampa, FL
            'us-place-1276600', -- West Palm Beach, FL
            'us-place-1278000', -- Wilton Manors, FL
            'us-place-1304000', -- Atlanta, GA
            'us-place-1322052', -- Decatur, GA
            'us-place-1369000', -- Savannah, GA
            'us-place-1571550', -- Honolulu, HI
            'us-place-1921000', -- Des Moines, IA
            'us-place-1608830', -- Boise, ID
            'us-place-1714000', -- Chicago, IL
            'us-place-1724582', -- Evanston, IL
            'us-place-1836003', -- Indianapolis, IN
            'us-place-2146027', -- Lexington, KY
            'us-place-2255000', -- New Orleans, LA
            'us-place-2507000', -- Boston, MA
            'us-place-2511000', -- Cambridge, MA
            'us-place-2546330', -- Northampton, MA
            'us-place-2555535', -- Provincetown, MA
            'us-place-2562535', -- Somerville, MA
            'us-place-2404000', -- Baltimore, MD
            'us-place-2472450', -- Silver Spring, MD
            'us-place-2603000', -- Ann Arbor, MI
            'us-place-2622000', -- Detroit, MI
            'us-place-2627880', -- Ferndale, MI
            'us-place-2670040', -- Royal Oak, MI
            'us-place-2743000', -- Minneapolis, MN
            'us-place-2758000', -- St. Paul, MN
            'us-place-2938000', -- Kansas City, MO
            'us-place-2965000', -- St. Louis, MO
            'us-place-3702140', -- Asheville, NC
            'us-place-3712000', -- Charlotte, NC
            'us-place-3719000', -- Durham, NC
            'us-place-3728000', -- Greensboro, NC
            'us-place-3755000', -- Raleigh, NC
            'us-place-3774440', -- Wilmington, NC
            'us-place-3825700', -- Fargo, ND
            'us-place-3137000', -- Omaha, NE
            'us-place-3401960', -- Asbury Park, NJ
            'us-place-3432250', -- Hoboken, NJ
            'us-place-3436000', -- Jersey City, NJ
            'us-place-3502000', -- Albuquerque, NM
            'us-place-3570500', -- Santa Fe, NM
            'us-place-3240000', -- Las Vegas, NV
            'us-place-3254600', -- Paradise, NV
            'us-place-3611000', -- Buffalo, NY
            'us-place-3651000', -- New York City, NY
            'us-place-3663000', -- Rochester, NY
            'us-place-3915000', -- Cincinnati, OH
            'us-place-3916000', -- Cleveland, OH
            'us-place-3918000', -- Columbus, OH
            'us-place-4103150', -- Astoria, OR
            'us-place-4159000', -- Portland, OR
            'us-place-4260000', -- Philadelphia, PA
            'us-place-4261000', -- Pittsburgh, PA
            'us-place-4459000', -- Providence, RI
            'us-place-4752006', -- Nashville, TN
            'us-place-4805000', -- Austin, TX
            'us-place-4819000', -- Dallas, TX
            'us-place-4827000', -- Fort Worth, TX
            'us-place-4835000', -- Houston, TX
            'us-place-4865000', -- San Antonio, TX
            'us-place-4967000', -- Salt Lake City, UT
            'us-place-5101000', -- Alexandria, VA
            'us-place-5103000', -- Arlington, VA
            'us-place-5157000', -- Norfolk, VA
            'us-place-5167000', -- Richmond, VA
            'us-place-5168000', -- Roanoke, VA
            'us-place-5182000', -- Virginia Beach, VA
            'us-place-5363000', -- Seattle, WA
            'us-place-5367000', -- Spokane, WA
            'us-place-5370000', -- Tacoma, WA
            'us-place-5374060', -- Vancouver, WA
            'us-place-5548000', -- Madison, WI
            'us-place-5553000' -- Milwaukee, WI
        ) then 'eligible'
        else 'outside_pilot'
    end
    from (select btrim(p_zip) as zip) input
    left join spotter_private.zip_centroids centroid on centroid.zip = input.zip
    left join spotter_private.training_zip_cities location on location.zip = centroid.zip;
$$;
